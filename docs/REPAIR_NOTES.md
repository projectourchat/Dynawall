# Universal Glass Engine — Repair Notes

This repair updates the existing engine in place. It is an integration improvement, not a claim that every Metal path has been validated on a physical Mac.

## Changes in this repair

- Connected scene-mod renderer preference propagation: instance override → manifest default → global inheritance.
- Routed legacy `GlassBackground` call sites through the shared renderer resolver, so built-in and scene-mod panel surfaces use the same global backend selection.
- Made global disable, global renderer `none`, and per-mod `none` resolve to no panel glass rather than silently falling back to native glass.
- Made the shared panel view observe both renderer-manager and settings changes so global switches can update existing surfaces.
- Added API 5 optical override fields to `GlassConfig` and mapped IOR, thickness, refraction, Fresnel, dispersion, roughness, fluid intensity/speed, caustics, edge light, tint, and radius into the Metal uniform configuration.
- Accepted the SDK's `animation.speed` spelling and boolean caustics preset values.
- Explicit material dispersion/fluid/caustics values can activate those material effects without requiring the corresponding global feature toggle; global toggles still provide defaults for materials that omit the property.
- Added a cropped NSView backdrop capture path for the requesting glass surface. The requesting Metal view is hidden during capture and capture is throttled to approximately 8 frames per second.
- Matched `CAMetalLayer.drawableSize` to the internal render scale and skipped stale-size drawables instead of presenting an uninitialized frame.
- Added display-link scheduling backpressure, hidden-view pausing, and a maximum animation-rate cap.
- Replaced misleading Metal capability assumptions with actual BGRA / RGBA16Float texture allocation probes and a conservative application texture cap.
- Applied `maxBlurRadius` as a cap on the material blur strength.

## Important limitations still requiring macOS work

- Backdrop capture currently uses a cropped `NSView` bitmap snapshot of the containing window. It is not a true compositor-level, per-z-layer scene graph capture. Complex overlapping glass, transparent foreground video, and multi-layer occlusion must be visually verified and may require deeper integration with Dynawall's wallpaper compositor.
- The captured backdrop is shared by the current engine backdrop manager. Multiple simultaneous surfaces can overwrite that shared capture; correct per-surface/per-layer backdrop ownership is still needed for a fully general compositor.
- Glass text/glyphs still use the native glyph-mask implementation. Global disable is respected, but the glyph shape itself does not yet use the custom Metal optical renderer.
- Adaptive GPU-time quality control, strict max-active-surface enforcement, and GPU-time-budget enforcement are not complete. The current implementation adds frame scheduling/rate limiting and render-scale/blur caps, but does not claim a complete adaptive controller.
- The current engine's optical model remains a screen-space approximation, not physical ray tracing.
- Intel HD Graphics 4000 compatibility is not verified. A Mac build, Metal shader compilation, visual testing, and profiling on the actual target are required.

## Validation performed in this environment

- `node sdk/tests/runtime.test.js` — passed.
- `node sdk/tests/templates.test.js` — passed.
- `node sdk/tests/glass_api5.test.js` — passed.
- `swiftc -frontend -parse Sources/Dynawall/*.swift` — passed.
- `swift build` — could not run here because this environment is Linux and does not provide AppKit (`no such module 'AppKit'`). This is an environment limitation, not evidence of a successful or failed macOS build.
