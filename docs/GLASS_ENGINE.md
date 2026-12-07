# Universal Glass Rendering Engine — Architecture Summary

## Goal

One shared glass system for every mod: **System Frosted Glass** (native) and **Dynawall Liquid Engine** (Metal), with global settings, per-mod overrides, and safe fallback.

## Implementation status

The project contains a shared renderer abstraction, a native backend, a Metal liquid backend, API 5 material helpers, and a repair pass that connects scene-mod preferences and legacy panel call sites to the shared resolver. The implementation is still a prototype requiring macOS/Metal integration testing; see `REPAIR_NOTES.md` for the exact remaining limitations.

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

## Feature overview

**System:** native materials, tint, corner, border, glyph glass, and panel glass.

**Liquid prototype:** cropped window-view backdrop capture, blur pyramid, height-field normals, screen-space refraction, Fresnel, specular approximation, roughness mix, absorption/tint, material-driven dispersion/fluid/caustics parameters, and preset-based configuration.

**SDK:** API 4 glass syntax remains supported; API 5 presets, material objects, `dy.materials`, and `glassRenderer` are available. The exact gaps and unverified paths are listed in `REPAIR_NOTES.md` and `TESTING.md`.
