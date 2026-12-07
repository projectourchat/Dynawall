# Dynawall Glass Engine — Testing & Optimization (Stage 8)

## Environment note

Automated tests below were executed in the development sandbox (**Linux**, Node.js).  
**macOS / Metal / NSVisualEffectView / CAMetalLayer paths were not executed on real hardware in this environment.**  
Claims about GPU timing, Intel HD 4000, or visual correctness on Sonoma require a Mac build.

## Automated tests (run anywhere with Node)

```bash
node sdk/tests/runtime.test.js      # API runtime / prelude
node sdk/tests/templates.test.js    # template scene smoke
node sdk/tests/glass_api5.test.js   # API 5 materials, schema, legacy glass
node sdk/tests/glass_integration.test.js # Swift-side integration wiring guards
```

### Results (this session)

| Suite | Result |
|-------|--------|
| `runtime.test.js` | Passed |
| `templates.test.js` | Passed |
| `glass_api5.test.js` | Passed |
| `glass_integration.test.js` | Passed |

Coverage includes: `dy.apiVersion === 5`, all material presets, `dy.materials.create` / `container`, schema `glass` + `glassRenderer`, API 4 `glass: true` and style strings.

## Manual / Mac-only test plan

### Renderer

- [ ] System backend initializes on launch
- [ ] Liquid backend initializes when Metal + shaders succeed
- [ ] Selecting System / Liquid / Automatic in Settings switches without restart
- [ ] Repeated switching (10×) does not leak resources or blank the wallpaper
- [ ] Forcing Liquid on unsupported GPU falls back to System; reason shown in Settings
- [ ] Global glass disable removes all glass; mod override cannot re-enable

### API 4 regression

- [ ] Existing `.dymod` with `glass: true` still draws
- [ ] `glassText` still fills glyphs
- [ ] Manifest `glass: "liquid"` still applies
- [ ] Mods without `glassRenderer` inherit global setting
- [ ] Glow (api 4) still works with glass present

### API 5

- [ ] Styles: crystal, water, prismatic, smoked, iridescent
- [ ] Material container nodes render children
- [ ] `dy.materials.create` / `container` from main.js
- [ ] Manifest `glassRenderer`: inherit / system / liquid / none

### Visual

- [ ] Rounded corners / soft edges
- [ ] Refraction / Fresnel on Liquid
- [ ] Dispersion (prismatic) subtle, not extreme
- [ ] Fluid animation time-based (not frame-count)
- [ ] Multiple overlapping surfaces, correct z-order
- [ ] No recursive backdrop feedback

### Performance (profile on device)

- [ ] 1 / 5 / 10 surfaces
- [ ] Static vs animated materials
- [ ] High-resolution / multi-display
- [ ] Long session (≥ 2 h) memory stable
- [ ] Glass GPU time within Settings budget when adaptive quality is on

### Hardware matrix

| Target | Status |
|--------|--------|
| Apple Silicon (Metal) | Not tested in this environment |
| Modern Intel Metal GPU | Not tested in this environment |
| Intel HD Graphics 4000 / Metal 2 / Sonoma | Not tested — **required** before claiming compatibility |
| No Metal / shader compile failure | Code path: LiquidEngine.shared == nil → system only |

## Optimization work present

- Shared Metal device / pipelines / texture pool across surfaces
- Blur pyramid reused; separable H/V blur
- Feature flags skip disabled passes (dispersion / fluid / caustics)
- Quality modes scale refraction / blur; Performance disables caustics
- Display-link callbacks are coalesced to avoid an unbounded main-queue backlog
- Hidden views can pause rendering; animation rate and render scale are capped
- Runtime shader compile (no Metal toolchain at `swift build` time)
- Automatic fallback to system glass where enabled

This is not a complete adaptive GPU-time controller; see `REPAIR_NOTES.md`.

## Known limitations

1. Backdrop capture uses a cropped `bitmapImageRep` snapshot of the containing window. It is not a true per-z-layer Dynawall compositor capture; overlapping surfaces and transparent foreground layers need Mac validation.
2. The backdrop manager currently shares one captured texture between surfaces, so fully correct simultaneous multi-surface backdrop ownership remains unfinished.
3. Glass text/glyphs still use the native glyph-mask path; custom Metal glyph refraction is not implemented.
4. Adaptive GPU-time quality control, strict active-surface limits, and GPU-time-budget enforcement remain unfinished.
5. Liquid composite is a screen-space approximation, not path-traced glass. Caustics are an approximation, not a photon simulation.
6. Physical device validation (especially Intel HD 4000) is still outstanding.

## Build (Mac)

```bash
swift build
# or
./scripts/build_app.sh
```
