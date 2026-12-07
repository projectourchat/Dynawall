// Dynawall · by Neoblizz7x
// Deep Glow, Metal side: shaders, pipeline states and the GPU textures of one glowing view.
//
// The shaders are compiled from source at run time (MTLDevice.makeLibrary(source:)), so the build needs no Metal
// toolchain: `swift build` and the GitHub workflow keep working unchanged.
//
// Pipeline (all intermediate targets are .rgba16Float, linear light, so >1.0 highlights survive):
//   capture (sRGB, premultiplied)
//     -> level 1 : linear + luminance soft-knee threshold + 13-tap Karis-averaged downsample   (1/2 size)
//     -> level 2…L : 13-tap tent downsample                                                    (1/4 … 1/128)
//     <- upsample: 9-tap tent, additive, per-level gain (this is the inverse-square falloff)
//     -> composite: chromatic aberration, lens dirt, tone map (ACES / Reinhard-Jodie), IGN dither, premultiplied out
// The result is drawn on a transparent CAMetalLayer ABOVE the crisp node: with alpha 0 the window server adds it to
// the picture (soft additive); with alpha = luminance it behaves like Screen. The crisp text is never resampled.

import Foundation
import SwiftUI
import AppKit
import Metal
import QuartzCore

// MARK: - Uniforms (must match DGUniforms in the shader below: 96 bytes, no implicit padding)

struct DGUniforms {
    var threshold: Float = 0.35
    var knee: Float = 0.5
    var intensity: Float = 1
    var filterRadius: Float = 1
    var stretch = SIMD2<Float>(1, 1)
    var chroma: Float = 0
    var dirt: Float = 0
    var toneMode: UInt32 = 0
    var blendMode: UInt32 = 0
    var pad0: Float = 0
    var pad1: Float = 0
    var mipWeights0 = SIMD4<Float>(repeating: 1)   // upsample gain for source level 0…3
    var mipWeights1 = SIMD4<Float>(repeating: 1)   // … level 4…7
    var tint = SIMD4<Float>(1, 1, 1, 1)            // linear RGB
}

extension ModGlow {
    /// Everything the shaders need for a capture of width x height pixels where one point is `k` pixels.
    /// `levels` is how deep the pyramid goes (2…7): just enough for `radius`, never smaller than 2 px at the top.
    func plan(pixelsPerPoint k: Double, width: Int, height: Int) -> (uniforms: DGUniforms, levels: Int) {
        var u = DGUniforms()
        u.threshold = Float(threshold)
        u.knee = Float(knee)
        u.intensity = Float(intensity)
        u.filterRadius = 1
        u.stretch = SIMD2<Float>(Float(stretch.x), Float(stretch.y))
        u.chroma = Float(chroma)
        u.dirt = Float(dirt)
        u.toneMode = tone == .aces ? 0 : 1
        u.blendMode = blend == .add ? 0 : 1

        let minDim = max(2, min(width, height))
        let byDim = max(2, min(7, Int(log2(Double(minDim)))))
        let radiusPx = max(1.0, radius * k)
        let need = Int(ceil(log2(radiusPx * 2.0))) + 1
        let levels = max(2, min(byDim, need))

        // Target weight of each pyramid level. Averaging already spreads energy over 4^level texels, so equal
        // weights give I ~ 1/r^2 (falloff 0.5). Lower falloff boosts the wide levels (haze), higher tightens.
        // Levels reaching far beyond `radius` fade out.
        var t = SIMD8<Double>(repeating: 0)
        for j in 1...levels {
            let reach = Double(1 << j)
            let fade = 1.0 / (1.0 + pow(reach / radiusPx, 4.0))
            let bias = pow(2.0, (0.5 - falloff) * 2.0 * Double(j - 1))
            t[j] = bias * fade
        }
        // The upsample chain accumulates (each level is added into the next finer one), so the gain applied when
        // level j is added is the ratio of its target weight to the one below.
        var gains = SIMD8<Float>(repeating: 1)
        for j in 2...levels {
            gains[j] = Float(min(4.0, max(0.0, t[j] / max(t[j - 1], 1e-4))))
        }
        u.mipWeights0 = SIMD4<Float>(gains[0], gains[1], gains[2], gains[3])
        u.mipWeights1 = SIMD4<Float>(gains[4], gains[5], gains[6], gains[7])

        // tint: sRGB -> linear so it multiplies light, not display values
        let c = NSColor(Color(hex: tint)).usingColorSpace(.sRGB) ?? .white
        func lin(_ v: CGFloat) -> Float {
            let x = Double(v)
            return Float(x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4))
        }
        u.tint = SIMD4<Float>(lin(c.redComponent), lin(c.greenComponent), lin(c.blueComponent), 1)
        return (u, levels)
    }
}

// MARK: - The shaders

enum DeepGlowMSL {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct DGUniforms {
    float  threshold;
    float  knee;
    float  intensity;
    float  filterRadius;
    float2 stretch;
    float  chroma;
    float  dirt;
    uint   toneMode;
    uint   blendMode;
    float  pad0;
    float  pad1;
    float4 mipWeights0;
    float4 mipWeights1;
    float4 tint;
};

struct DGVOut {
    float4 position [[position]];
    float2 uv;
};

// One big triangle covers the target; no vertex buffer needed.
vertex DGVOut dg_vertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));
    DGVOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

// ---- colour helpers ---------------------------------------------------------------------------------------------

inline float dg_luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }   // Rec.709 luminance Y

inline float3 dg_srgb_to_linear(float3 c) {
    return select(pow((c + 0.055) / 1.055, float3(2.4)), c / 12.92, c <= 0.04045);
}

inline float3 dg_linear_to_srgb(float3 c) {
    c = max(c, 0.0);
    return select(1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, c * 12.92, c <= 0.0031308);
}

// Quadratic soft knee on luminance: below (threshold - knee) nothing, above threshold everything, and a smooth
// parabola in between, so edges fade in instead of popping (no shimmer when something animates across it).
inline float3 dg_soft_knee(float3 c, float threshold, float knee) {
    float y = dg_luma(c);
    float kw = threshold * knee + 1e-4;
    float rq = clamp(y - threshold + kw, 0.0, 2.0 * kw);
    rq = rq * rq * 0.25 / kw;
    return c * (max(rq, y - threshold) / max(y, 1e-5));
}

// One tap of the source: premultiplied sRGB -> linear light (un-premultiply, decode, premultiply), then threshold.
inline float3 dg_tap_first(texture2d<float> src, sampler s, float2 uv, constant DGUniforms &u) {
    float4 t = src.sample(s, uv);
    float a = t.a;
    float3 straight = t.rgb / max(a, 1e-4);
    float3 lin = dg_srgb_to_linear(straight) * a;
    return dg_soft_knee(lin, u.threshold, u.knee);
}

inline float3 dg_aces(float3 x) {   // Narkowicz ACES filmic fit
    return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
}

inline float3 dg_reinhard_jodie(float3 c) {   // Reinhard on luminance and on channels, blended: keeps saturation
    float l = dg_luma(c);
    float3 tc = c / (c + 1.0);
    return mix(c / (l + 1.0), tc, tc);
}

// Interleaved gradient noise (Jimenez): cheap, blue-ish noise that is stable over the screen.
inline float dg_ign(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))); }

// ---- pass 1: threshold + 13-tap Karis-averaged downsample ---------------------------------------------------------
// The 13 taps form 5 overlapping boxes (4 corners + centre). Each box is weighted by 1 / (1 + luma) so a single
// very bright pixel cannot dominate: no fireflies / shimmer from 1-px UI highlights.
fragment float4 dg_down_first(DGVOut in [[stage_in]],
                              texture2d<float> src [[texture(0)]],
                              constant DGUniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 px = float2(1.0 / float(src.get_width()), 1.0 / float(src.get_height())) * u.stretch;
    float2 uv = in.uv;
    float3 a = dg_tap_first(src, s, uv + px * float2(-2.0, -2.0), u);
    float3 b = dg_tap_first(src, s, uv + px * float2( 0.0, -2.0), u);
    float3 c = dg_tap_first(src, s, uv + px * float2( 2.0, -2.0), u);
    float3 d = dg_tap_first(src, s, uv + px * float2(-2.0,  0.0), u);
    float3 e = dg_tap_first(src, s, uv, u);
    float3 f = dg_tap_first(src, s, uv + px * float2( 2.0,  0.0), u);
    float3 g = dg_tap_first(src, s, uv + px * float2(-2.0,  2.0), u);
    float3 h = dg_tap_first(src, s, uv + px * float2( 0.0,  2.0), u);
    float3 i = dg_tap_first(src, s, uv + px * float2( 2.0,  2.0), u);
    float3 j = dg_tap_first(src, s, uv + px * float2(-1.0, -1.0), u);
    float3 k = dg_tap_first(src, s, uv + px * float2( 1.0, -1.0), u);
    float3 l = dg_tap_first(src, s, uv + px * float2(-1.0,  1.0), u);
    float3 m = dg_tap_first(src, s, uv + px * float2( 1.0,  1.0), u);

    float3 g0 = (a + b + d + e) * 0.25;
    float3 g1 = (b + c + e + f) * 0.25;
    float3 g2 = (d + e + g + h) * 0.25;
    float3 g3 = (e + f + h + i) * 0.25;
    float3 g4 = (j + k + l + m) * 0.25;
    float w0 = 0.125 / (1.0 + dg_luma(g0));
    float w1 = 0.125 / (1.0 + dg_luma(g1));
    float w2 = 0.125 / (1.0 + dg_luma(g2));
    float w3 = 0.125 / (1.0 + dg_luma(g3));
    float w4 = 0.500 / (1.0 + dg_luma(g4));
    float3 col = (g0 * w0 + g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) / (w0 + w1 + w2 + w3 + w4);
    return float4(col, 1.0);
}

// ---- pass 2…L: standard 13-tap downsample (Jimenez, CoD: Advanced Warfare) -----------------------------------------
fragment float4 dg_down(DGVOut in [[stage_in]],
                        texture2d<float> src [[texture(0)]],
                        constant DGUniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 px = float2(1.0 / float(src.get_width()), 1.0 / float(src.get_height())) * u.stretch;
    float2 uv = in.uv;
    float3 a = src.sample(s, uv + px * float2(-2.0, -2.0)).rgb;
    float3 b = src.sample(s, uv + px * float2( 0.0, -2.0)).rgb;
    float3 c = src.sample(s, uv + px * float2( 2.0, -2.0)).rgb;
    float3 d = src.sample(s, uv + px * float2(-2.0,  0.0)).rgb;
    float3 e = src.sample(s, uv).rgb;
    float3 f = src.sample(s, uv + px * float2( 2.0,  0.0)).rgb;
    float3 g = src.sample(s, uv + px * float2(-2.0,  2.0)).rgb;
    float3 h = src.sample(s, uv + px * float2( 0.0,  2.0)).rgb;
    float3 i = src.sample(s, uv + px * float2( 2.0,  2.0)).rgb;
    float3 j = src.sample(s, uv + px * float2(-1.0, -1.0)).rgb;
    float3 k = src.sample(s, uv + px * float2( 1.0, -1.0)).rgb;
    float3 l = src.sample(s, uv + px * float2(-1.0,  1.0)).rgb;
    float3 m = src.sample(s, uv + px * float2( 1.0,  1.0)).rgb;
    float3 col = e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
    return float4(col, 1.0);
}

// ---- upsample: 9-tap tent, ADDED onto the finer level (fixed-function additive blending) -----------------------
// `level` is the index of the coarse source level; its gain comes from the uniforms.
fragment float4 dg_up(DGVOut in [[stage_in]],
                      texture2d<float> src [[texture(0)]],
                      constant DGUniforms &u [[buffer(0)]],
                      constant uint &level [[buffer(1)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 d = float2(1.0 / float(src.get_width()), 1.0 / float(src.get_height())) * u.filterRadius * u.stretch;
    float2 uv = in.uv;
    float3 c = src.sample(s, uv).rgb * 4.0;
    c += (src.sample(s, uv + float2(-d.x, 0.0)).rgb + src.sample(s, uv + float2(d.x, 0.0)).rgb
        + src.sample(s, uv + float2(0.0, -d.y)).rgb + src.sample(s, uv + float2(0.0, d.y)).rgb) * 2.0;
    c += src.sample(s, uv + float2(-d.x, -d.y)).rgb + src.sample(s, uv + float2(d.x, -d.y)).rgb
       + src.sample(s, uv + float2(-d.x,  d.y)).rgb + src.sample(s, uv + float2(d.x,  d.y)).rgb;
    float w = (level < 4u) ? u.mipWeights0[level] : u.mipWeights1[level - 4u];
    return float4(c * (w / 16.0), 0.0);
}

// ---- composite ----------------------------------------------------------------------------------------------------
fragment float4 dg_composite(DGVOut in [[stage_in]],
                             texture2d<float> glow [[texture(0)]],
                             texture2d<float> dirtTex [[texture(1)]],
                             constant DGUniforms &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_zero, filter::linear);
    constexpr sampler ds(coord::normalized, address::repeat, filter::linear);
    float2 uv = in.uv;

    // Spectral dispersion: red is sampled slightly outward, blue slightly inward, along the radius from the centre.
    float2 dir = uv - 0.5;
    float ca = u.chroma * 0.04;
    float3 g;
    g.r = glow.sample(s, uv + dir * ca).r;
    g.g = glow.sample(s, uv).g;
    g.b = glow.sample(s, uv - dir * ca).b;
    g *= u.intensity * u.tint.rgb;

    // Lens dirt: a low-frequency mask multiplied by the glow that is already there, so dust only lights up near lights.
    float dirtMask = dirtTex.sample(ds, uv * 1.5).r;
    g *= 1.0 + u.dirt * 4.0 * dirtMask * saturate(dg_luma(g) * 4.0);

    g = (u.toneMode == 0u) ? dg_aces(g) : dg_reinhard_jodie(g);   // roll highlights off instead of clipping
    float3 srgb = dg_linear_to_srgb(g);

    // Triangular-PDF dither (two IGN samples) of one 8-bit step, so the soft halo does not band on dark backgrounds.
    // It fades out where there is no glow, so the empty margin stays perfectly transparent.
    float n = dg_ign(in.position.xy) + dg_ign(in.position.xy + float2(5.588238, 5.588238)) - 1.0;
    float gate = saturate(max(srgb.r, max(srgb.g, srgb.b)) * 64.0);
    srgb = saturate(srgb + n * (1.0 / 255.0) * gate);

    // Premultiplied output. alpha 0 = soft additive over whatever is behind; alpha = luminance = Screen:
    // out = glow + behind * (1 - a)  ==  1 - (1 - behind) * (1 - glow) for grey glow.
    float a = (u.blendMode == 0u) ? 0.0 : saturate(dg_luma(srgb));
    return float4(srgb, a);
}
"""#
}

// MARK: - Engine (one per app: device, queue, pipelines)

/// Main-thread only. `shared` is nil when the Mac has no Metal device or the shaders failed to compile;
/// then every glow property is simply ignored (the reason is logged in Settings > Developer).
final class DeepGlowEngine {
    static let shared: DeepGlowEngine? = DeepGlowEngine()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let psoDownFirst: MTLRenderPipelineState
    private let psoDown: MTLRenderPipelineState
    private let psoUp: MTLRenderPipelineState
    private let psoComposite: MTLRenderPipelineState
    private let dirt: MTLTexture
    private let compositeDesc = MTLRenderPassDescriptor()

    private init?() {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else {
            ModConsole.shared.log("glow", "error", "Deep Glow is off: no Metal device")
            return nil
        }
        do {
            let lib = try dev.makeLibrary(source: DeepGlowMSL.source, options: nil)
            psoDownFirst = try DeepGlowEngine.pso(dev, lib, "dg_down_first", .rgba16Float, additive: false)
            psoDown = try DeepGlowEngine.pso(dev, lib, "dg_down", .rgba16Float, additive: false)
            psoUp = try DeepGlowEngine.pso(dev, lib, "dg_up", .rgba16Float, additive: true)
            psoComposite = try DeepGlowEngine.pso(dev, lib, "dg_composite", .bgra8Unorm, additive: false)
        } catch {
            ModConsole.shared.log("glow", "error", "Deep Glow is off: shader setup failed: \(error.localizedDescription)")
            return nil
        }
        guard let dt = DeepGlowEngine.makeDirt(dev) else {
            ModConsole.shared.log("glow", "error", "Deep Glow is off: could not create the lens dirt texture")
            return nil
        }
        device = dev
        queue = q
        dirt = dt
        compositeDesc.colorAttachments[0].loadAction = .clear
        compositeDesc.colorAttachments[0].storeAction = .store
        compositeDesc.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    }

    private static func pso(_ dev: MTLDevice, _ lib: MTLLibrary, _ fragment: String,
                            _ format: MTLPixelFormat, additive: Bool) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "dg_vertex")
        d.fragmentFunction = lib.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = format
        if additive {
            d.colorAttachments[0].isBlendingEnabled = true
            d.colorAttachments[0].rgbBlendOperation = .add
            d.colorAttachments[0].alphaBlendOperation = .add
            d.colorAttachments[0].sourceRGBBlendFactor = .one
            d.colorAttachments[0].destinationRGBBlendFactor = .one
            d.colorAttachments[0].sourceAlphaBlendFactor = .one
            d.colorAttachments[0].destinationAlphaBlendFactor = .one
        }
        return try dev.makeRenderPipelineState(descriptor: d)
    }

    /// A 256 x 256 tileable low-frequency "dust and bokeh" mask, made once.
    private static func makeDirt(_ dev: MTLDevice) -> MTLTexture? {
        let n = 256
        var acc = [Float](repeating: 0, count: n * n)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(UInt64(1) << 53)
        }
        for _ in 0..<60 {
            let cx = Int(rnd() * Double(n)), cy = Int(rnd() * Double(n))
            let r = 6 + rnd() * 34
            let amp = Float(0.25 + rnd() * 0.75)
            let reach = Int(r * 2)
            for dy in -reach...reach {
                for dx in -reach...reach {
                    let d = hypot(Double(dx), Double(dy)) / r
                    if d >= 2 { continue }
                    let x = ((cx + dx) % n + n) % n
                    let y = ((cy + dy) % n + n) % n
                    acc[y * n + x] += Float(exp(-d * d * 1.5)) * amp
                }
            }
        }
        var px = [UInt8](repeating: 0, count: n * n)
        for i in 0..<(n * n) { px[i] = UInt8(min(1, acc[i]) * 255) }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: n, height: n, mipmapped: false)
        td.usage = .shaderRead
        guard let tex = dev.makeTexture(descriptor: td) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: px, bytesPerRow: n)
        return tex
    }

    func makeTargets(width: Int, height: Int) -> GlowTargets? {
        GlowTargets(device: device, width: width, height: height)
    }

    // MARK: encoding

    private func pass(_ cb: MTLCommandBuffer, _ desc: MTLRenderPassDescriptor, _ pso: MTLRenderPipelineState,
                      _ tex: MTLTexture, _ u: inout DGUniforms, level: UInt32? = nil, dirtTex: MTLTexture? = nil) {
        guard let enc = cb.makeRenderCommandEncoder(descriptor: desc) else { return }
        enc.setRenderPipelineState(pso)
        enc.setFragmentTexture(tex, index: 0)
        if let d = dirtTex { enc.setFragmentTexture(d, index: 1) }
        enc.setFragmentBytes(&u, length: MemoryLayout<DGUniforms>.stride, index: 0)
        if var lv = level { enc.setFragmentBytes(&lv, length: MemoryLayout<UInt32>.stride, index: 1) }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Runs the whole bloom for one capture and presents it. Allocates nothing that outlives the call
    /// (textures, pass descriptors and bytes are all prepared in `GlowTargets`).
    /// `sync`: present together with the current Core Animation transaction (the layer must have
    /// `presentsWithTransaction = true`), so the halo and the crisp node appear in the very same frame.
    func encode(_ t: GlowTargets, levels: Int, uniforms: DGUniforms, drawable: CAMetalDrawable, sync: Bool = false,
                completion: @escaping () -> Void) {
        guard let cb = queue.makeCommandBuffer() else { completion(); return }
        var u = uniforms
        let L = max(2, min(7, levels))

        pass(cb, t.downDesc[1], psoDownFirst, t.tex[0], &u)
        for i in 2...L { pass(cb, t.downDesc[i], psoDown, t.tex[i - 1], &u) }
        var i = L - 1
        while i >= 1 {
            pass(cb, t.upDesc[i], psoUp, t.tex[i + 1], &u, level: UInt32(i + 1))
            i -= 1
        }
        compositeDesc.colorAttachments[0].texture = drawable.texture
        pass(cb, compositeDesc, psoComposite, t.tex[1], &u, dirtTex: dirt)

        cb.addCompletedHandler { _ in completion() }
        if sync {
            cb.commit()
            cb.waitUntilScheduled()
            drawable.present()
        } else {
            cb.present(drawable)
            cb.commit()
        }
    }
}

// MARK: - Per-view GPU state

/// The textures, CPU bitmap and pass descriptors for one glowing view at one size. Rebuilt only when the size changes.
final class GlowTargets {
    let width: Int
    let height: Int
    /// tex[0] = the captured content (bgra8); tex[1…7] = the pyramid (rgba16Float, 1/2 … 1/128).
    let tex: [MTLTexture]
    let downDesc: [MTLRenderPassDescriptor]   // index 1…7, load action .dontCare (every texel is rewritten)
    let upDesc: [MTLRenderPassDescriptor]     // index 1…7, load action .load (the upsample is added on top)
    /// Premultiplied BGRA8 pixels of the capture. A CGContext draws straight into this memory every frame.
    let bitmap: UnsafeMutableRawPointer
    let context: CGContext

    init?(device: MTLDevice, width: Int, height: Int) {
        self.width = width
        self.height = height

        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        sd.usage = .shaderRead
        sd.storageMode = .managed
        guard let src = device.makeTexture(descriptor: sd) else { return nil }

        var textures: [MTLTexture] = [src]
        var downs: [MTLRenderPassDescriptor] = [MTLRenderPassDescriptor()]
        var ups: [MTLRenderPassDescriptor] = [MTLRenderPassDescriptor()]
        for level in 1...7 {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                              width: max(1, width >> level), height: max(1, height >> level),
                                                              mipmapped: false)
            td.usage = [.renderTarget, .shaderRead]
            td.storageMode = .private
            guard let t = device.makeTexture(descriptor: td) else { return nil }
            textures.append(t)
            let down = MTLRenderPassDescriptor()
            down.colorAttachments[0].texture = t
            down.colorAttachments[0].loadAction = .dontCare
            down.colorAttachments[0].storeAction = .store
            downs.append(down)
            let up = MTLRenderPassDescriptor()
            up.colorAttachments[0].texture = t
            up.colorAttachments[0].loadAction = .load
            up.colorAttachments[0].storeAction = .store
            ups.append(up)
        }

        let bytes = width * height * 4
        let mem = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16)
        memset(mem, 0, bytes)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: mem, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: cs, bitmapInfo: info) else {
            mem.deallocate()
            return nil
        }
        tex = textures
        downDesc = downs
        upDesc = ups
        bitmap = mem
        context = ctx
    }

    deinit { bitmap.deallocate() }

    func clear() { memset(bitmap, 0, width * height * 4) }

    func upload() {
        tex[0].replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                       withBytes: bitmap, bytesPerRow: width * 4)
    }
}
