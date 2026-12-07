# Universal Glass Rendering Engine — Architecture Summary

## Goal

One shared glass system for every mod: **System Frosted Glass** (native) and **Dynawall Liquid Engine** (Metal), with global settings, per-mod overrides, and safe fallback.

## Stages delivered

| Stage | Focus | Key artifacts |
|-------|--------|----------------|
| 1 | Inspection | Existing NSVisualEffectView glass + Deep Glow Metal patterns |
| 2 | Abstraction | `GlassRenderer.swift`, `GlassSettings`, manager, Settings UI, per-mod `glassRenderer` |
| 3 | Liquid foundation | `LiquidGlassEngine.swift` — device, pool, backdrop, mask, composite, CAMetalLayer view |
| 4 | Core optics | Normals, refraction, Fresnel, GGX, roughness, blur pyramid, Beer–Lambert |
| 5 | Advanced | Dispersion, fluid, caustics, iridescence, presets (crystal/water/prismatic/smoked/iridescent) |
| 6 | SDK API 5 | Schema, `dy.materials`, dy.d.ts, material containers, MOD_SDK.md |
| 8 | Testing | `glass_api5.test.js`, TESTING.md, regression of API 4 glass strings |

## Runtime resolution order

1. Global glass enabled  
2. Material / node glass on  
3. Per-mod `glassRenderer` (or manifest)  
4. Global renderer (system / liquid / automatic)  
5. Hardware + engine capability  
6. Fallback to system  

## Files (primary)

- `Sources/Dynawall/GlassRenderer.swift` — protocol, settings, manager  
- `Sources/Dynawall/LiquidGlassEngine.swift` — Metal engine + MSL  
- `Sources/Dynawall/Glass.swift` / `GlassBackdrop.swift` — materials + system views  
- `Sources/Dynawall/ModScene.swift` — scene glass + material parse  
- `Sources/Dynawall/Mods.swift` / `Models.swift` — manifest + persistence  
- `sdk/runtime/prelude.js`, `sdk/dy.d.ts`, `sdk/manifest.schema.json`  
- `docs/MOD_SDK.md`, `docs/TESTING.md`, `docs/GLASS_ENGINE.md`

## Enabling both renderers

1. Settings → **Performance** → **Glass Rendering**  
2. Enable glass globally  
3. Choose **System Frosted Glass** or **Dynawall Liquid Engine** (or Automatic)  
4. Optional effect toggles (refraction, dispersion, fluid, caustics) apply to Liquid  
5. Per mod: Settings → Mods → Glass renderer (Follow Global / System / Liquid / Disabled)  

## Supported feature list

**System:** native materials, tint, corner, border, glyph glass, panel glass  

**Liquid:** backdrop sample, blur pyramid, height-field normals, refraction, Fresnel, GGX specular, roughness mix, absorption/tint, dispersion, fluid animation, caustics approx, iridescence, multi-surface pool, quality modes, automatic fallback  

**SDK:** API 4 glass preserved; API 5 presets, material objects, `dy.materials`, `glassRenderer`
