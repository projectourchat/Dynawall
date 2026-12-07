// Dynawall · by Neoblizz7x
// Liquid Glass Engine – Stage 3 foundation + Stage 4 core optics.
// Metal device, capability checks, resource management, backdrop capture,
// surface masks, blur pyramid, and optical composite.
//
// Stage 4 optics (screen-space approximation, not full ray tracing):
//   • Height-field normals (central differences)
//   • Snell-inspired refraction UV offset
//   • Schlick Fresnel
//   • GGX specular highlights + roughness
//   • Separable blur pyramid (downsample + H/V Gaussian)
//   • Beer-Lambert absorption + material tint
//
// Shaders are compiled from source at run time (same pattern as Deep Glow) so
// `swift build` and the GitHub workflow need no Metal toolchain.
// Stage 5: chromatic dispersion, fluid distortion, animated normals,
// screen-space caustics, iridescence, and material presets.

import Foundation
import SwiftUI
import AppKit
import Metal
import MetalKit
import QuartzCore
import CoreVideo
import Combine

// MARK: - Capability probe

struct LiquidGlassCapabilities: Equatable {
    var hasMetal: Bool = false
    var supportsRGBA16Float: Bool = false
    var supportsBGRA8Unorm: Bool = false
    var maxTextureSize: Int = 0
    var isAppleSilicon: Bool = false
    var recommendedMaxSurfaces: Int = 4
    var recommendedMaxScale: Double = 1.0
    var featureSetDescription: String = "none"

    var canRunLiquid: Bool {
        hasMetal && supportsBGRA8Unorm && maxTextureSize >= 1024
    }
}

// MARK: - Uniforms (must match LGUniforms in the MSL source; explicit layout)

/// Optical + surface uniforms. Keep layout identical on Swift and MSL sides.
/// Size is a multiple of 16 bytes for constant-buffer alignment.
struct LGUniforms {
    // Material / appearance
    var tint = SIMD4<Float>(1, 1, 1, 0.15)          // rgb + opacity used as absorption mix
    var absorption = SIMD3<Float>(0, 0, 0)          // Beer-Lambert σ_a per channel
    var padAbs: Float = 0

    var ior: Float = 1.45                           // index of refraction (n2)
    var thickness: Float = 0.8                      // relative optical path 0…1+
    var roughness: Float = 0.2                      // 0 = mirror, 1 = fully diffuse
    var refractionStrength: Float = 0.55            // screen-space UV offset scale

    var fresnelStrength: Float = 0.85
    var specularStrength: Float = 0.8
    var borderStrength: Float = 0.6
    var highlightStrength: Float = 0.7

    var blurStrength: Float = 1                     // 0…1 → pyramid mix
    var cornerRadius: Float = 28                    // pixels
    var lightDir = SIMD2<Float>(-0.35, -0.65)       // screen-space light (xy), z implied positive
    var padLight: Float = 0

    var surfaceSize = SIMD2<Float>(1, 1)            // pixels
    var invSurfaceSize = SIMD2<Float>(1, 1)
    var time: Float = 0
    /// bit0 refraction, bit1 lighting, bit2 edge, bit3 absorption,
    /// bit4 dispersion, bit5 fluid, bit6 caustics, bit7 iridescence
    var flags: UInt32 = 0

    // Stage 5 advanced
    var dispersionStrength: Float = 0               // 0…1 chromatic split
    var fluidIntensity: Float = 0                   // 0…1 wave amplitude on height/normals
    var fluidSpeed: Float = 0.4                     // animation rate
    var causticsStrength: Float = 0                 // 0…1 screen-space caustic approx
    var iridescenceStrength: Float = 0              // 0…1 thin-film style hue shift
    var padAdv0: Float = 0
    var padAdv1: Float = 0
    var padAdv2: Float = 0
}

// MARK: - Metal Shading Language (Stage 4 core optics + Stage 5 advanced)

enum LiquidGlassMSL {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct LGUniforms {
    float4 tint;
    float3 absorption;
    float  padAbs;
    float  ior;
    float  thickness;
    float  roughness;
    float  refractionStrength;
    float  fresnelStrength;
    float  specularStrength;
    float  borderStrength;
    float  highlightStrength;
    float  blurStrength;
    float  cornerRadius;
    float2 lightDir;
    float  padLight;
    float2 surfaceSize;
    float2 invSurfaceSize;
    float  time;
    uint   flags;
    float  dispersionStrength;
    float  fluidIntensity;
    float  fluidSpeed;
    float  causticsStrength;
    float  iridescenceStrength;
    float  padAdv0;
    float  padAdv1;
    float  padAdv2;
};

struct LGVOut {
    float4 position [[position]];
    float2 uv;
};

vertex LGVOut lg_vertex(uint vid [[vertex_id]]) {
    float2 positions[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 uvs[3]       = { float2(0, 1),   float2(2, 1),  float2(0, -1) };
    LGVOut o;
    o.position = float4(positions[vid], 0, 1);
    o.uv = uvs[vid];
    return o;
}

// ---- Math helpers ----

static float roundedRectSDF(float2 uv, float2 halfSize, float corner) {
    float2 p = (uv - 0.5) * 2.0;
    float2 b = halfSize - float2(corner);
    float2 d = abs(p) * halfSize - b;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - corner;
}

// Analytic fluid: sum of low-amplitude sines (elapsed time, not frame count)
// h_fluid = A1*sin(k1*u + w1*t) + A2*sin(k2*v - w2*t) + ...
static float fluidHeight(float2 uv, float t, float intensity, float speed) {
    if (intensity < 0.001) return 0.0;
    float s = speed;
    float a = intensity * 0.045;
    float h = 0.0;
    h += a * 1.00 * sin(6.28318 * (uv.x * 2.7 + t * 0.35 * s));
    h += a * 0.70 * sin(6.28318 * (uv.y * 3.1 - t * 0.28 * s) + 1.2);
    h += a * 0.45 * sin(6.28318 * ((uv.x + uv.y) * 1.9 + t * 0.22 * s) + 2.4);
    h += a * 0.30 * sin(6.28318 * ((uv.x - uv.y) * 4.2 - t * 0.40 * s) + 0.7);
    return h;
}

static float surfaceHeight(float2 uv, float cornerUV, float t, float fluidI, float fluidS) {
    float sdf = roundedRectSDF(uv, float2(0.5), cornerUV);
    float h = saturate(1.0 - smoothstep(-0.08, 0.0, sdf));
    float2 d = uv - 0.5;
    h *= exp(-dot(d, d) * 2.2);
    h += fluidHeight(uv, t, fluidI, fluidS);
    return h;
}

static float3 surfaceNormal(float2 uv, float cornerUV, float2 invSize, float t, float fluidI, float fluidS) {
    float du = max(invSize.x * 1.5, 1e-4);
    float dv = max(invSize.y * 1.5, 1e-4);
    float hL = surfaceHeight(uv - float2(du, 0), cornerUV, t, fluidI, fluidS);
    float hR = surfaceHeight(uv + float2(du, 0), cornerUV, t, fluidI, fluidS);
    float hD = surfaceHeight(uv - float2(0, dv), cornerUV, t, fluidI, fluidS);
    float hU = surfaceHeight(uv + float2(0, dv), cornerUV, t, fluidI, fluidS);
    float dhdu = (hR - hL) / (2.0 * du);
    float dhdv = (hU - hD) / (2.0 * dv);
    return normalize(float3(-dhdu * 0.55, -dhdv * 0.55, 1.0));
}

static float schlickFresnel(float cosTheta, float ior) {
    float r0 = (1.0 - ior) / (1.0 + ior);
    r0 *= r0;
    float m = saturate(1.0 - cosTheta);
    float m2 = m * m;
    return r0 + (1.0 - r0) * m2 * m2 * m;
}

static float dGGX(float NdotH, float alpha) {
    float a2 = alpha * alpha;
    float d = (NdotH * NdotH) * (a2 - 1.0) + 1.0;
    return a2 / (3.14159265 * d * d + 1e-6);
}

static float2 refractionOffset(float3 N, float thickness, float strength, float ior) {
    float eta = 1.0 / max(ior, 1.01);
    return N.xy * ((1.0 - eta) * thickness * strength * 0.35);
}

static float3 beerLambert(float3 sigmaA, float path) {
    return exp(-sigmaA * max(path, 0.0));
}

// Cheap iridescence: view-dependent hue shift (thin-film inspired, not physical stack)
static float3 iridescence(float NdotV, float strength) {
    if (strength < 0.001) return float3(1.0);
    float x = (1.0 - NdotV) * 6.28318 * 1.7;
    float3 hue = 0.5 + 0.5 * float3(sin(x), sin(x + 2.094), sin(x + 4.189));
    return mix(float3(1.0), hue, saturate(strength));
}

// Screen-space caustic approximation from refracted direction field / gradients
static float causticPattern(float2 uv, float3 N, float t, float strength) {
    if (strength < 0.001) return 0.0;
    float2 g = N.xy * 4.0;
    float c = 0.0;
    c += sin((uv.x * 18.0 + g.x * 3.0) + t * 0.7);
    c += sin((uv.y * 16.0 - g.y * 2.5) - t * 0.55);
    c += sin(((uv.x + uv.y) * 12.0 + g.x - g.y) + t * 0.4);
    c = c / 3.0;
    // Soft bright bands, stable (no high-freq noise flicker)
    float band = pow(saturate(c * 0.5 + 0.5), 3.0);
    return band * strength * 0.35;
}

static float4 sampleBlurred(texture2d<float> tex, sampler s, float2 uv, float2 texel, float strength) {
    if (strength < 0.02) return tex.sample(s, uv);
    float r = mix(0.6, 4.0, saturate(strength));
    float4 c = float4(0);
    float wsum = 0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            float w = exp(-0.35 * float(x*x + y*y));
            c += tex.sample(s, uv + float2(x, y) * texel * r) * w;
            wsum += w;
        }
    }
    return c / wsum;
}

// Chromatic dispersion: sample R/G/B at slightly different UVs
static float3 sampleDispersed(texture2d<float> tex, sampler s, float2 uv, float2 baseOff, float strength) {
    if (strength < 0.001) {
        return tex.sample(s, uv + baseOff).rgb;
    }
    // Wavelength-dependent eta approximation → offset scale
    float2 oR = baseOff * (1.0 + 0.55 * strength);
    float2 oG = baseOff;
    float2 oB = baseOff * (1.0 - 0.45 * strength);
    float r = tex.sample(s, clamp(uv + oR, 0.001, 0.999)).r;
    float g = tex.sample(s, clamp(uv + oG, 0.001, 0.999)).g;
    float b = tex.sample(s, clamp(uv + oB, 0.001, 0.999)).b;
    return float3(r, g, b);
}

// ---- Passes ----

fragment float4 lg_downsample(
    LGVOut in [[stage_in]],
    texture2d<float> src [[texture(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    return src.sample(s, in.uv);
}

fragment float4 lg_blur_h(
    LGVOut in [[stage_in]],
    constant LGUniforms &u [[buffer(0)]],
    texture2d<float> src [[texture(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 texel = float2(u.invSurfaceSize.x, 0);
    float4 c = float4(0);
    float w[5] = { 0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216 };
    c += src.sample(s, in.uv) * w[0];
    for (int i = 1; i <= 4; i++) {
        c += src.sample(s, in.uv + texel * float(i) * 1.5) * w[i];
        c += src.sample(s, in.uv - texel * float(i) * 1.5) * w[i];
    }
    return c;
}

fragment float4 lg_blur_v(
    LGVOut in [[stage_in]],
    constant LGUniforms &u [[buffer(0)]],
    texture2d<float> src [[texture(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 texel = float2(0, u.invSurfaceSize.y);
    float4 c = float4(0);
    float w[5] = { 0.227027, 0.1945946, 0.1216216, 0.054054, 0.016216 };
    c += src.sample(s, in.uv) * w[0];
    for (int i = 1; i <= 4; i++) {
        c += src.sample(s, in.uv + texel * float(i) * 1.5) * w[i];
        c += src.sample(s, in.uv - texel * float(i) * 1.5) * w[i];
    }
    return c;
}

fragment float4 lg_composite(
    LGVOut in [[stage_in]],
    constant LGUniforms &u [[buffer(0)]],
    texture2d<float> backdrop [[texture(0)]],
    texture2d<float> maskTex  [[texture(1)]],
    texture2d<float> blurTex  [[texture(2)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);

    float2 uv = in.uv;
    float mask = maskTex.sample(s, uv).r;

    float cornerUV = clamp(u.cornerRadius * u.invSurfaceSize.x, 0.01, 0.45);
    float sdf = roundedRectSDF(uv, float2(0.5), cornerUV);
    float edge = 1.0 - smoothstep(-0.02, 0.01, sdf);
    mask = min(mask, edge);
    if (mask < 0.004) return float4(0);

    float fluidI = ((u.flags & 32u) != 0u) ? u.fluidIntensity : 0.0;
    float fluidS = u.fluidSpeed;

    float3 N = surfaceNormal(uv, cornerUV, u.invSurfaceSize, u.time, fluidI, fluidS);
    float h = surfaceHeight(uv, cornerUV, u.time, fluidI, fluidS);
    float path = u.thickness * (0.35 + 0.65 * saturate(h));

    float3 V = float3(0, 0, 1);
    float NdotV = saturate(dot(N, V));

    // Base refraction offset
    float2 baseOff = float2(0);
    if ((u.flags & 1u) != 0u && u.refractionStrength > 0.001) {
        baseOff = refractionOffset(N, u.thickness, u.refractionStrength, u.ior);
    }

    // Optional fluid UV distortion (independent of optical thickness)
    if (fluidI > 0.001) {
        baseOff += N.xy * fluidI * 0.08;
    }

    // Backdrop sample: dispersion splits channels when enabled
    float3 sharpRGB;
    float3 blurRGB;
    if ((u.flags & 16u) != 0u && u.dispersionStrength > 0.001) {
        sharpRGB = sampleDispersed(backdrop, s, uv, baseOff, u.dispersionStrength);
        if (blurTex.get_width() > 1) {
            blurRGB = sampleDispersed(blurTex, s, uv, baseOff, u.dispersionStrength * 0.7);
        } else {
            blurRGB = sampleBlurred(backdrop, s, clamp(uv + baseOff, 0.001, 0.999), u.invSurfaceSize, u.blurStrength).rgb;
        }
    } else {
        float2 sampleUV = clamp(uv + baseOff, 0.001, 0.999);
        sharpRGB = backdrop.sample(s, sampleUV).rgb;
        if (blurTex.get_width() > 1) {
            blurRGB = blurTex.sample(s, sampleUV).rgb;
        } else {
            blurRGB = sampleBlurred(backdrop, s, sampleUV, u.invSurfaceSize, u.blurStrength).rgb;
        }
    }

    float blurMix = saturate(u.blurStrength * 0.65 + u.roughness * 0.55);
    float3 back = mix(sharpRGB, blurRGB, blurMix);

    // Absorption / tint
    float3 trans = float3(1.0);
    if ((u.flags & 8u) != 0u) {
        float3 sigma = u.absorption + (1.0 - u.tint.rgb) * u.tint.a * 1.8;
        trans = beerLambert(sigma, path);
    } else {
        trans = mix(float3(1.0), u.tint.rgb, saturate(u.tint.a * 1.5));
    }
    float3 transmitted = back * trans;

    // Iridescence on transmission
    if ((u.flags & 128u) != 0u && u.iridescenceStrength > 0.001) {
        transmitted *= iridescence(NdotV, u.iridescenceStrength);
    }

    float F = schlickFresnel(NdotV, u.ior) * u.fresnelStrength;

    // Specular GGX
    float3 spec = float3(0);
    if ((u.flags & 2u) != 0u && u.specularStrength > 0.01) {
        float3 L = normalize(float3(u.lightDir, 0.75));
        float3 H = normalize(V + L);
        float NdotH = saturate(dot(N, H));
        float NdotL = saturate(dot(N, L));
        float alpha = max(0.04, u.roughness * u.roughness);
        float D = dGGX(NdotH, alpha);
        float FH = schlickFresnel(saturate(dot(H, V)), u.ior);
        float specTerm = D * FH * NdotL * u.specularStrength;
        spec = float3(specTerm);
        if ((u.flags & 128u) != 0u && u.iridescenceStrength > 0.001) {
            spec *= iridescence(NdotV, u.iridescenceStrength * 0.8);
        }
    }

    // Rim
    float rim = 0;
    if ((u.flags & 4u) != 0u && u.borderStrength > 0.01) {
        float rimSDF = abs(sdf);
        rim = (1.0 - smoothstep(0.0, 0.028, rimSDF)) * u.borderStrength * 0.6;
        rim *= (0.5 + 0.5 * F);
    }

    float fillHL = 0;
    if (u.highlightStrength > 0.01) {
        float2 d = uv - float2(0.28, 0.22);
        fillHL = exp(-dot(d, d) * 6.5) * u.highlightStrength * 0.22 * (1.0 - u.roughness * 0.5);
    }

    // Caustics (additive, masked to surface interior)
    float caust = 0;
    if ((u.flags & 64u) != 0u) {
        caust = causticPattern(uv, N, u.time, u.causticsStrength) * edge;
    }

    float3 reflectionProxy = mix(float3(0.92), float3(1.0), F);
    float3 color = (1.0 - F) * transmitted + F * reflectionProxy * 0.35 + spec + float3(rim + fillHL + caust);

    float alpha = saturate(mask * (0.50 + 0.35 * u.blurStrength + 0.15 * F));
    return float4(color * alpha, alpha);
}

fragment float4 lg_mask_fill(LGVOut in [[stage_in]]) {
    return float4(1, 1, 1, 1);
}
"""#
}

// MARK: - Texture pool

/// Reuses MTLTextures of matching size/format to avoid per-frame allocations.
final class LiquidTexturePool {
    private struct Key: Hashable {
        var width: Int
        var height: Int
        var format: UInt  // MTLPixelFormat.rawValue
    }
    private var free: [Key: [MTLTexture]] = [:]
    private let device: MTLDevice
    private let lock = NSLock()

    init(device: MTLDevice) {
        self.device = device
    }

    func obtain(width: Int, height: Int, format: MTLPixelFormat, usage: MTLTextureUsage = [.shaderRead, .renderTarget]) -> MTLTexture? {
        let w = max(1, width)
        let h = max(1, height)
        let key = Key(width: w, height: h, format: format.rawValue)
        lock.lock()
        defer { lock.unlock() }
        if var list = free[key], let t = list.popLast() {
            free[key] = list
            return t
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        desc.usage = usage
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)
    }

    func recycle(_ texture: MTLTexture) {
        let key = Key(width: texture.width, height: texture.height, format: texture.pixelFormat.rawValue)
        lock.lock()
        defer { lock.unlock() }
        var list = free[key] ?? []
        if list.count < 6 {
            list.append(texture)
            free[key] = list
        }
    }

    func drain() {
        lock.lock()
        free.removeAll()
        lock.unlock()
    }
}

// MARK: - Backdrop Manager (Stage 3)

/// Captures the content that should appear *behind* a glass surface.
/// Stage 3 approach: render the wallpaper container (minus the glass surface itself)
/// into a CVPixelBuffer / MTLTexture via the window’s layer hierarchy when possible,
/// with a safe solid-color / cached fallback so the engine never crashes.
///
/// Important constraints (from the master prompt):
/// - Do not sample private other-app windows.
/// - Exclude the current glass surface from its own backdrop.
/// - Avoid recursive feedback.
/// - Respect Dynawall z-order (video → bg mods → widgets → mid mods → subjects → top mods).
final class LiquidBackdropManager {
    private let device: MTLDevice
    private let pool: LiquidTexturePool
    private var cached: MTLTexture?
    private var cachedSize: CGSize = .zero
    private var frameID: UInt64 = 0
    private let lock = NSLock()

    /// Solid fallback colour (linear-ish dark) used when capture is unavailable.
    private var fallbackColor = SIMD4<Float>(0.08, 0.09, 0.11, 1)

    init(device: MTLDevice, pool: LiquidTexturePool) {
        self.device = device
        self.pool = pool
    }

    /// Advance the frame counter. Call once per wallpaper frame if desired.
    func beginFrame() {
        lock.lock()
        frameID &+= 1
        lock.unlock()
    }

    var currentFrameID: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return frameID
    }

    /// Obtain the latest captured backdrop texture at the requested pixel size.
    /// If no capture is available, create a deterministic fallback texture.
    func backdropTexture(width: Int, height: Int, commandBuffer: MTLCommandBuffer?) -> MTLTexture? {
        let w = max(1, width)
        let h = max(1, height)

        lock.lock()
        if let c = cached, c.width == w, c.height == h {
            lock.unlock()
            return c
        }
        lock.unlock()

        // Allocate / fill solid fallback
        guard let tex = pool.obtain(width: w, height: h, format: .bgra8Unorm,
                                    usage: [.shaderRead, .renderTarget, .shaderWrite]) else {
            return nil
        }
        fillSolid(tex, color: fallbackColor, commandBuffer: commandBuffer)
        lock.lock()
        if let old = cached { pool.recycle(old) }
        cached = tex
        cachedSize = CGSize(width: w, height: h)
        lock.unlock()
        return tex
    }

    /// Best-effort capture from an NSView hierarchy (e.g. the wallpaper container
    /// with the requesting glass surface temporarily hidden). Called infrequently;
    /// results are cached until the next explicit update or size change.
    func updateFromView(_ view: NSView, scale: CGFloat, commandBuffer: MTLCommandBuffer?) {
        updateFromView(view, rect: view.bounds, scale: scale)
    }

    /// Capture a cropped region of a parent view. The caller is responsible for
    /// temporarily hiding the requesting glass view to prevent self-capture.
    func updateFromView(_ view: NSView, rect: CGRect, scale: CGFloat) {
        let bounds = rect.intersection(view.bounds)
        guard bounds.width > 1, bounds.height > 1 else { return }
        let w = max(1, Int(ceil(bounds.width * scale)))
        let h = max(1, Int(ceil(bounds.height * scale)))

        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        guard let cg = rep.cgImage, let tex = makeTexture(from: cg, width: w, height: h) else { return }
        lock.lock()
        if let old = cached { pool.recycle(old) }
        cached = tex
        cachedSize = CGSize(width: w, height: h)
        frameID &+= 1
        lock.unlock()
    }

    /* legacy implementation retained below for source compatibility
    private func legacyUpdateFromView(_ view: NSView, scale: CGFloat, commandBuffer: MTLCommandBuffer?) {
        let bounds = view.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }
        let w = max(1, Int(ceil(bounds.width * scale)))
        let h = max(1, Int(ceil(bounds.height * scale)))

        // Use a bitmap rep as a portable path that does not require private WindowServer APIs.
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)

        guard let cg = rep.cgImage else { return }
        guard let tex = makeTexture(from: cg, width: w, height: h) else { return }

        lock.lock()
        if let old = cached { pool.recycle(old) }
        cached = tex
        cachedSize = CGSize(width: w, height: h)
        lock.unlock()
    }
    */

    /// Update the solid fallback colour (e.g. from average wallpaper tone).
    func setFallbackColor(_ color: SIMD4<Float>) {
        lock.lock()
        fallbackColor = color
        lock.unlock()
    }

    func release() {
        lock.lock()
        if let c = cached { pool.recycle(c) }
        cached = nil
        lock.unlock()
    }

    // MARK: helpers

    private func fillSolid(_ texture: MTLTexture, color: SIMD4<Float>, commandBuffer: MTLCommandBuffer?) {
        // Prefer a blit/fill via render pass if we have a command buffer; otherwise leave uninitialized
        // (caller should treat it as opaque dark).
        guard let cb = commandBuffer,
              let encoder = cb.makeBlitCommandEncoder() else { return }
        // No direct solid-fill on blit; use a tiny clear via render pass instead.
        encoder.endEncoding()

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = texture
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        rp.colorAttachments[0].clearColor = MTLClearColor(red: Double(color.x),
                                                          green: Double(color.y),
                                                          blue: Double(color.z),
                                                          alpha: Double(color.w))
        if let re = cb.makeRenderCommandEncoder(descriptor: rp) {
            re.endEncoding()
        }
    }

    private func makeTexture(from image: CGImage, width: Int, height: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                            width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .renderTarget]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        // Draw the CGImage into a bitmap of the right size, then upload.
        let bytesPerRow = width * 4
        var data = [UInt8](repeating: 0, count: bytesPerRow * height)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: &data, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                  space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                    withBytes: data, bytesPerRow: bytesPerRow)
        return tex
    }
}

// MARK: - Surface resources

/// GPU resources owned by one glass surface.
final class LiquidGlassSurface {
    let id: UUID
    var width: Int = 0
    var height: Int = 0
    var mask: MTLTexture?
    var output: MTLTexture?
    /// Blur pyramid: level 0 = half-res, level 1 = quarter, …
    var blurLevels: [MTLTexture] = []
    var blurTemp: MTLTexture?       // ping-pong for separable blur
    var uniforms = LGUniforms()
    var lastFrameID: UInt64 = 0
    static let maxBlurLevels = 3

    init(id: UUID = UUID()) {
        self.id = id
    }

    func ensureSize(width: Int, height: Int, pool: LiquidTexturePool) {
        let w = max(1, width)
        let h = max(1, height)
        if self.width == w, self.height == h, mask != nil, output != nil { return }
        release(pool: pool)
        mask = pool.obtain(width: w, height: h, format: .r8Unorm, usage: [.shaderRead, .renderTarget])
        output = pool.obtain(width: w, height: h, format: .bgra8Unorm, usage: [.shaderRead, .renderTarget])
        // Build blur pyramid (half, quarter, eighth)
        var lw = w, lh = h
        for _ in 0..<Self.maxBlurLevels {
            lw = max(1, lw / 2)
            lh = max(1, lh / 2)
            if let t = pool.obtain(width: lw, height: lh, format: .bgra8Unorm, usage: [.shaderRead, .renderTarget]) {
                blurLevels.append(t)
            }
        }
        blurTemp = pool.obtain(width: max(1, w / 2), height: max(1, h / 2),
                               format: .bgra8Unorm, usage: [.shaderRead, .renderTarget])
        self.width = w
        self.height = h
        uniforms.surfaceSize = SIMD2<Float>(Float(w), Float(h))
        uniforms.invSurfaceSize = SIMD2<Float>(1 / Float(w), 1 / Float(h))
    }

    func release(pool: LiquidTexturePool) {
        if let m = mask { pool.recycle(m) }
        if let o = output { pool.recycle(o) }
        for t in blurLevels { pool.recycle(t) }
        if let t = blurTemp { pool.recycle(t) }
        mask = nil
        output = nil
        blurLevels = []
        blurTemp = nil
        width = 0
        height = 0
    }
}

// MARK: - Engine (shared, one per app)

/// Main-thread preferred. `shared` is nil when Metal is unavailable or shaders fail;
/// the manager then keeps the system backend active.
final class LiquidGlassEngine {
    static let shared: LiquidGlassEngine? = LiquidGlassEngine()

    let device: MTLDevice
    let capabilities: LiquidGlassCapabilities
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let psoComposite: MTLRenderPipelineState
    private let psoMaskFill: MTLRenderPipelineState
    private let psoDownsample: MTLRenderPipelineState
    private let psoBlurH: MTLRenderPipelineState
    private let psoBlurV: MTLRenderPipelineState
    private let pool: LiquidTexturePool
    let backdrop: LiquidBackdropManager

    private var surfaces: [UUID: LiquidGlassSurface] = [:]
    private let lock = NSLock()
    private var startTime = CACurrentMediaTime()

    private init?() {
        var caps = LiquidGlassCapabilities()
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else {
            ModConsole.shared.log("glass", "error", "Liquid Engine off: no Metal device")
            return nil
        }
        caps.hasMetal = true
        // Probe the formats actually used by this renderer instead of inferring
        // texture dimensions from maxBufferLength or assuming format support.
        caps.maxTextureSize = 4096 // conservative app-level cap; Metal exposes no portable max-2D query here
        #if arch(arm64)
        caps.isAppleSilicon = true
        #else
        caps.isAppleSilicon = false
        #endif
        let bgraProbe = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        bgraProbe.usage = [.shaderRead, .renderTarget]
        caps.supportsBGRA8Unorm = dev.makeTexture(descriptor: bgraProbe) != nil
        let probe = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 64, height: 64, mipmapped: false)
        probe.usage = [.shaderRead, .renderTarget]
        caps.supportsRGBA16Float = dev.makeTexture(descriptor: probe) != nil

        caps.recommendedMaxSurfaces = caps.isAppleSilicon ? 10 : 4
        caps.recommendedMaxScale = caps.isAppleSilicon ? 1.0 : 0.75
        caps.featureSetDescription = "Metal \(dev.supportsFamily(.apple1) ? "Apple" : "GPU") / \(dev.name)"

        let lib: MTLLibrary
        let psoC: MTLRenderPipelineState
        let psoM: MTLRenderPipelineState
        let psoD: MTLRenderPipelineState
        let psoBH: MTLRenderPipelineState
        let psoBV: MTLRenderPipelineState
        do {
            lib = try dev.makeLibrary(source: LiquidGlassMSL.source, options: nil)
            psoC = try LiquidGlassEngine.makePSO(dev, lib, fragment: "lg_composite", format: .bgra8Unorm, blend: true)
            psoM = try LiquidGlassEngine.makePSO(dev, lib, fragment: "lg_mask_fill", format: .r8Unorm, blend: false)
            psoD = try LiquidGlassEngine.makePSO(dev, lib, fragment: "lg_downsample", format: .bgra8Unorm, blend: false)
            psoBH = try LiquidGlassEngine.makePSO(dev, lib, fragment: "lg_blur_h", format: .bgra8Unorm, blend: false)
            psoBV = try LiquidGlassEngine.makePSO(dev, lib, fragment: "lg_blur_v", format: .bgra8Unorm, blend: false)
        } catch {
            ModConsole.shared.log("glass", "error", "Liquid Engine off: shader setup failed: \(error.localizedDescription)")
            return nil
        }

        device = dev
        queue = q
        library = lib
        psoComposite = psoC
        psoMaskFill = psoM
        psoDownsample = psoD
        psoBlurH = psoBH
        psoBlurV = psoBV
        pool = LiquidTexturePool(device: dev)
        backdrop = LiquidBackdropManager(device: dev, pool: pool)
        capabilities = {
            var c = caps
            c.hasMetal = true
            return c
        }()

        ModConsole.shared.log("glass", "info",
            "Liquid Engine ready (Stage 4 optics) on \(dev.name) · max surfaces \(caps.recommendedMaxSurfaces)")
    }

    private static func makePSO(_ dev: MTLDevice, _ lib: MTLLibrary,
                                fragment: String, format: MTLPixelFormat,
                                blend: Bool) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "lg_vertex")
        d.fragmentFunction = lib.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = format
        if blend {
            d.colorAttachments[0].isBlendingEnabled = true
            d.colorAttachments[0].sourceRGBBlendFactor = .one
            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            d.colorAttachments[0].sourceAlphaBlendFactor = .one
            d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try dev.makeRenderPipelineState(descriptor: d)
    }

    // MARK: Surface lifecycle

    func acquireSurface(id: UUID = UUID()) -> LiquidGlassSurface {
        lock.lock()
        defer { lock.unlock() }
        if let s = surfaces[id] { return s }
        let s = LiquidGlassSurface(id: id)
        surfaces[id] = s
        return s
    }

    func releaseSurface(id: UUID) {
        lock.lock()
        if let s = surfaces.removeValue(forKey: id) {
            s.release(pool: pool)
        }
        lock.unlock()
    }

    func releaseAllSurfaces() {
        lock.lock()
        for s in surfaces.values { s.release(pool: pool) }
        surfaces.removeAll()
        lock.unlock()
        backdrop.release()
        pool.drain()
    }

    var activeSurfaceCount: Int {
        lock.lock(); defer { lock.unlock() }
        return surfaces.count
    }

    // MARK: Render one surface (Stage 3 composite)

    /// Shared command queue for external present / blit work.
    var commandQueue: MTLCommandQueue { queue }

    /// Renders a glass panel into `surface.output` (Stage 4 core optics).
    /// Pipeline: mask → backdrop → blur pyramid → composite (normals, refraction, Fresnel, GGX, absorption).
    @discardableResult
    func render(surface: LiquidGlassSurface,
                configuration: GlassConfiguration,
                environment: GlassRenderEnvironment) -> MTLTexture? {
        let scale = max(1, environment.scale)
        let renderScale = CGFloat(min(1.0, max(0.25, configuration.settings.maxRenderScale)))
        let w = max(1, Int(ceil(environment.size.width * scale * renderScale)))
        let h = max(1, Int(ceil(environment.size.height * scale * renderScale)))

        surface.ensureSize(width: w, height: h, pool: pool)
        guard let mask = surface.mask, let output = surface.output else { return nil }

        // --- Uniforms from material + global settings ---
        let mat = configuration.material
        let settings = configuration.settings
        var u = surface.uniforms
        u.surfaceSize = SIMD2<Float>(Float(w), Float(h))
        u.invSurfaceSize = SIMD2<Float>(1 / Float(w), 1 / Float(h))
        u.cornerRadius = Float(mat.corner) * Float(scale)
        u.blurStrength = min(Float(mat.blur), Float(min(48.0, max(0.0, settings.maxBlurRadius)) / 48.0))
        u.borderStrength = Float(mat.border)
        u.highlightStrength = Float(mat.highlight)
        u.time = Float(CACurrentMediaTime() - startTime)

        // Optical defaults keyed by material preset
        u.dispersionStrength = 0
        u.fluidIntensity = 0
        u.fluidSpeed = 0.4
        u.causticsStrength = 0
        u.iridescenceStrength = 0
        switch mat.style {
        case .frosted:
            u.ior = 1.52; u.thickness = 0.55; u.roughness = 0.72
            u.refractionStrength = 0.12; u.fresnelStrength = 0.35; u.specularStrength = 0.25
        case .bright:
            u.ior = 1.50; u.thickness = 0.45; u.roughness = 0.40
            u.refractionStrength = 0.28; u.fresnelStrength = 0.55; u.specularStrength = 0.55
        case .liquid:
            u.ior = 1.40; u.thickness = 0.90; u.roughness = 0.12
            u.refractionStrength = 0.70; u.fresnelStrength = 0.90; u.specularStrength = 0.85
            u.fluidIntensity = 0.25; u.fluidSpeed = 0.45
        case .crystal:
            u.ior = 1.55; u.thickness = 0.85; u.roughness = 0.06
            u.refractionStrength = 0.85; u.fresnelStrength = 0.95; u.specularStrength = 1.0
            u.dispersionStrength = 0.12
        case .water:
            u.ior = 1.333; u.thickness = 1.0; u.roughness = 0.08
            u.refractionStrength = 0.75; u.fresnelStrength = 0.80; u.specularStrength = 0.9
            u.fluidIntensity = 0.55; u.fluidSpeed = 0.6
            u.causticsStrength = 0.45
        case .prismatic:
            u.ior = 1.62; u.thickness = 0.7; u.roughness = 0.05
            u.refractionStrength = 0.9; u.fresnelStrength = 1.0; u.specularStrength = 1.0
            u.dispersionStrength = 0.35
        case .smoked:
            u.ior = 1.50; u.thickness = 0.9; u.roughness = 0.45
            u.refractionStrength = 0.2; u.fresnelStrength = 0.4; u.specularStrength = 0.35
        case .iridescent:
            u.ior = 1.48; u.thickness = 0.6; u.roughness = 0.1
            u.refractionStrength = 0.55; u.fresnelStrength = 0.9; u.specularStrength = 0.85
            u.dispersionStrength = 0.08; u.iridescenceStrength = 0.65
        case .off:
            u.ior = 1.45; u.thickness = 0.5; u.roughness = 0.3
            u.refractionStrength = 0.3; u.fresnelStrength = 0.5; u.specularStrength = 0.4
        }

        // API 5 material overrides. Values are validated again at the renderer boundary.
        if let v = mat.opticalIOR, v.isFinite { u.ior = Float(min(2.5, max(1.0, v))) }
        if let v = mat.opticalThickness, v.isFinite { u.thickness = Float(min(2.0, max(0.0, v))) }
        if let v = mat.opticalRefraction, v.isFinite { u.refractionStrength = Float(min(1.0, max(0.0, v))) }
        if let v = mat.opticalFresnel, v.isFinite { u.fresnelStrength = Float(min(1.0, max(0.0, v))) }
        if let v = mat.opticalDispersion, v.isFinite { u.dispersionStrength = Float(min(1.0, max(0.0, v))) }
        if let v = mat.opticalRoughness, v.isFinite { u.roughness = Float(min(1.0, max(0.0, v))) }
        if let v = mat.opticalFluidIntensity, v.isFinite { u.fluidIntensity = Float(min(1.0, max(0.0, v))) }
        if let v = mat.opticalFluidSpeed, v.isFinite { u.fluidSpeed = Float(min(4.0, max(0.0, v))) }
        if let v = mat.opticalCaustics, v.isFinite { u.causticsStrength = Float(min(1.0, max(0.0, v))) }
        if let v = mat.opticalEdgeLight, v.isFinite { u.highlightStrength = Float(min(1.0, max(0.0, v))) }

        // Quality scaling
        switch configuration.quality {
        case .performance:
            u.refractionStrength *= 0.5
            u.blurStrength = min(u.blurStrength, 0.55)
            u.dispersionStrength *= 0.4
            u.fluidIntensity *= 0.5
            u.causticsStrength = 0
        case .high:
            break
        case .maximum:
            u.refractionStrength = min(1.0, u.refractionStrength * 1.15)
        case .automatic:
            break
        }

        let c = NSColor(Color(hex: mat.tint)).usingColorSpace(.sRGB) ?? .white
        u.tint = SIMD4<Float>(Float(c.redComponent), Float(c.greenComponent),
                              Float(c.blueComponent), Float(mat.tintOpacity))
        let absScale = Float(mat.tintOpacity) * 1.2
        u.absorption = SIMD3<Float>(
            max(0, 1 - Float(c.redComponent)) * absScale,
            max(0, 1 - Float(c.greenComponent)) * absScale,
            max(0, 1 - Float(c.blueComponent)) * absScale
        )

        var flags: UInt32 = 0
        if settings.enableRefraction { flags |= 1 }
        if settings.enableDynamicLighting { flags |= 2 }
        if settings.enableEdgeHighlights { flags |= 4 }
        if mat.tintOpacity > 0.02 { flags |= 8 }
        // Advanced (Stage 5): honour global toggles; presets seed the strengths above
        if (settings.enableChromaticDispersion || mat.opticalDispersion != nil) && u.dispersionStrength > 0.001 { flags |= 16 }
        if (settings.enableFluidDistortion || mat.opticalFluidIntensity != nil) && u.fluidIntensity > 0.001 { flags |= 32 }
        if (settings.enableCaustics || mat.opticalCaustics != nil) && u.causticsStrength > 0.001 { flags |= 64 }
        if u.iridescenceStrength > 0.001 { flags |= 128 }
        // If global dispersion/fluid/caustics on but preset left strength 0, give a gentle default
        if settings.enableChromaticDispersion && mat.opticalDispersion == nil && u.dispersionStrength < 0.001 {
            u.dispersionStrength = 0.1; flags |= 16
        }
        if settings.enableFluidDistortion && mat.opticalFluidIntensity == nil && u.fluidIntensity < 0.001 {
            u.fluidIntensity = 0.2; flags |= 32
        }
        if settings.enableCaustics && mat.opticalCaustics == nil && u.causticsStrength < 0.001 {
            u.causticsStrength = 0.25; flags |= 64
        }
        u.flags = flags
        surface.uniforms = u

        guard let cb = queue.makeCommandBuffer() else { return nil }

        // 1. Mask
        encodeSimple(cb, texture: mask, pso: psoMaskFill, clear: true)

        // 2. Backdrop
        let back = backdrop.backdropTexture(width: w, height: h, commandBuffer: cb)

        // 3. Blur pyramid (downsample → separable blur at level 0)
        var blurForComposite: MTLTexture? = nil
        if let back = back, !surface.blurLevels.isEmpty, u.blurStrength > 0.05 {
            blurForComposite = buildBlurPyramid(cb: cb, source: back, surface: surface, uniforms: &surface.uniforms)
        }

        // 4. Composite (normals, refraction, Fresnel, GGX, absorption)
        do {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = output
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].storeAction = .store
            rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
                enc.setRenderPipelineState(psoComposite)
                enc.setFragmentBytes(&surface.uniforms, length: MemoryLayout<LGUniforms>.stride, index: 0)
                if let back = back { enc.setFragmentTexture(back, index: 0) }
                enc.setFragmentTexture(mask, index: 1)
                // Bind blur level 0 (or a 1×1 dummy is avoided by shader size check)
                if let blur = blurForComposite {
                    enc.setFragmentTexture(blur, index: 2)
                } else if let back = back {
                    enc.setFragmentTexture(back, index: 2)
                }
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
        }

        cb.commit()
        surface.lastFrameID = backdrop.currentFrameID
        return output
    }

    // MARK: Blur pyramid helpers

    private func encodeSimple(_ cb: MTLCommandBuffer, texture: MTLTexture,
                              pso: MTLRenderPipelineState, clear: Bool) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = texture
        rp.colorAttachments[0].loadAction = clear ? .clear : .dontCare
        rp.colorAttachments[0].storeAction = .store
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
            enc.setRenderPipelineState(pso)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
    }

    /// Downsample backdrop into level 0, then separable blur. Returns the blurred level-0 texture.
    private func buildBlurPyramid(cb: MTLCommandBuffer, source: MTLTexture,
                                  surface: LiquidGlassSurface,
                                  uniforms: inout LGUniforms) -> MTLTexture? {
        guard let level0 = surface.blurLevels.first else { return nil }

        // Downsample source → level0
        encodeTextured(cb, dest: level0, source: source, pso: psoDownsample, uniforms: nil)

        // Separable blur into level0 (via temp if available)
        if let temp = surface.blurTemp {
            var u = uniforms
            u.invSurfaceSize = SIMD2<Float>(1 / Float(level0.width), 1 / Float(level0.height))
            u.surfaceSize = SIMD2<Float>(Float(level0.width), Float(level0.height))
            encodeTextured(cb, dest: temp, source: level0, pso: psoBlurH, uniforms: u)
            encodeTextured(cb, dest: level0, source: temp, pso: psoBlurV, uniforms: u)
        }
        return level0
    }

    private func encodeTextured(_ cb: MTLCommandBuffer, dest: MTLTexture, source: MTLTexture,
                                pso: MTLRenderPipelineState, uniforms: LGUniforms?) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = dest
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        if let enc = cb.makeRenderCommandEncoder(descriptor: rp) {
            enc.setRenderPipelineState(pso)
            if var u = uniforms {
                enc.setFragmentBytes(&u, length: MemoryLayout<LGUniforms>.stride, index: 0)
            }
            enc.setFragmentTexture(source, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }
    }
}

// MARK: - SwiftUI view that displays a Liquid surface (Stage 3)

/// Hosts a CAMetalLayer and asks the engine to render into it.
/// Used when the resolved renderer is `.liquid` and the engine is available.
struct LiquidGlassView: NSViewRepresentable {
    var configuration: GlassConfiguration
    var surfaceID: UUID

    func makeNSView(context: Context) -> LiquidGlassNSView {
        let v = LiquidGlassNSView(surfaceID: surfaceID)
        v.configuration = configuration
        return v
    }

    func updateNSView(_ nsView: LiquidGlassNSView, context: Context) {
        nsView.configuration = configuration
        nsView.needsDisplay = true
    }
}

final class LiquidGlassNSView: NSView {
    let surfaceID: UUID
    var configuration: GlassConfiguration?
    private var metalLayer: CAMetalLayer?
    private var displayLink: CVDisplayLink?
    private var surface: LiquidGlassSurface?
    private var lastBackdropCapture: CFTimeInterval = 0
    private var lastDrawTime: CFTimeInterval = 0
    private let frameScheduleLock = NSLock()
    private var frameScheduled = false

    init(surfaceID: UUID) {
        self.surfaceID = surfaceID
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            tearDown()
            return
        }
        setupLayer()
        startDisplayLink()
    }

    override func layout() {
        super.layout()
        guard let ml = metalLayer else { return }
        let scale = window?.backingScaleFactor ?? 2
        ml.contentsScale = scale
        ml.frame = bounds
        ml.drawableSize = CGSize(width: max(1, bounds.width * scale),
                                 height: max(1, bounds.height * scale))
    }

    private func setupLayer() {
        guard metalLayer == nil, let engine = LiquidGlassEngine.shared else { return }
        let ml = CAMetalLayer()
        ml.device = engine.device
        ml.pixelFormat = .bgra8Unorm
        ml.framebufferOnly = false
        ml.isOpaque = false
        ml.contentsScale = window?.backingScaleFactor ?? 2
        layer = ml
        metalLayer = ml
        surface = engine.acquireSurface(id: surfaceID)
    }

    private func tearDown() {
        stopDisplayLink()
        if let s = surface {
            LiquidGlassEngine.shared?.releaseSurface(id: s.id)
            surface = nil
        }
        metalLayer = nil
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        var link: CVDisplayLink?
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard let link = link else { return }
        displayLink = link
        let callback: CVDisplayLinkOutputCallback = { _, _, _, _, _, user in
            guard let user else { return kCVReturnSuccess }
            let view = Unmanaged<LiquidGlassNSView>.fromOpaque(user).takeUnretainedValue()
            view.scheduleDrawFrame()
            return kCVReturnSuccess
        }
        CVDisplayLinkSetOutputCallback(link, callback, Unmanaged.passUnretained(self).toOpaque())
        CVDisplayLinkStart(link)
    }

    private func scheduleDrawFrame() {
        frameScheduleLock.lock()
        guard !frameScheduled else { frameScheduleLock.unlock(); return }
        frameScheduled = true
        frameScheduleLock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.frameScheduleLock.lock(); self.frameScheduled = false; self.frameScheduleLock.unlock()
            self.drawFrame()
        }
    }

    private func stopDisplayLink() {
        if let link = displayLink {
            CVDisplayLinkStop(link)
            displayLink = nil
        }
    }

    private func drawFrame() {
        guard let engine = LiquidGlassEngine.shared,
              let ml = metalLayer,
              let config = configuration,
              let surface = surface else { return }

        let now = CACurrentMediaTime()
        guard !(config.settings.pauseWhenHidden && (window == nil || isHidden)) else { return }
        let maxRate = max(1, min(120, config.settings.maxAnimationRate))
        guard now - lastDrawTime >= 1.0 / maxRate else { return }
        lastDrawTime = now
        let scale = ml.contentsScale
        let renderScale = CGFloat(min(1.0, max(0.25, config.settings.maxRenderScale)))
        // CAMetalLayer drawable is deliberately matched to the engine's internal
        // render size; CoreAnimation scales it to the view bounds on composition.
        ml.drawableSize = CGSize(
            width: max(1, ceil(bounds.width * scale * renderScale)),
            height: max(1, ceil(bounds.height * scale * renderScale))
        )
        guard let drawable = ml.nextDrawable() else { return }

        // Capture the actual window content behind this surface. Hide only this
        // requesting NSView during capture to prevent the surface capturing itself.
        if let root = window?.contentView, CACurrentMediaTime() - lastBackdropCapture >= 0.12 {
            let rect = convert(bounds, to: root).intersection(root.bounds)
            if rect.width > 1, rect.height > 1 {
                let wasHidden = isHidden
                isHidden = true
                engine.backdrop.updateFromView(root, rect: rect, scale: scale)
                isHidden = wasHidden
                lastBackdropCapture = CACurrentMediaTime()
            }
        }
        let env = GlassRenderEnvironment(
            size: bounds.size,
            scale: scale,
            isVisible: window != nil && !isHidden,
            surfaceID: surfaceID
        )

        // Render into the surface’s own output, then blit to the drawable.
        guard let out = engine.render(surface: surface, configuration: config, environment: env),
              let cb = engine.commandQueue.makeCommandBuffer() else { return }

        // Drawable size is set to the internal output dimensions above. If the
        // platform returns a stale drawable during a resize, skip this frame
        // rather than presenting an uninitialised/blank texture.
        guard out.width == drawable.texture.width, out.height == drawable.texture.height else { return }
        if let blit = cb.makeBlitCommandEncoder() {
            blit.copy(from: out, sourceSlice: 0, sourceLevel: 0,
                      sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: out.width, height: out.height, depth: 1),
                      to: drawable.texture, destinationSlice: 0, destinationLevel: 0,
                      destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.endEncoding()
        }

        cb.present(drawable)
        cb.commit()
    }

    deinit {
        tearDown()
    }
}
