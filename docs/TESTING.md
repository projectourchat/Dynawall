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
```

### Results (this session)

| Suite | Result |
|-------|--------|
| `runtime.test.js` | Passed |
| `templates.test.js` | Passed |
| `glass_api5.test.js` | Passed |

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

## Optimization checklist (implemented)

- Shared Metal device / pipelines / texture pool across surfaces
- Blur pyramid reused; separable H/V blur
- Feature flags skip disabled passes (dispersion / fluid / caustics)
- Quality modes scale refraction / blur; Performance disables caustics
- Runtime shader compile (no Metal toolchain at `swift build` time)
- Automatic fallback to system glass

## Known limitations

1. Backdrop capture is best-effort (`bitmapImageRep` / solid fallback); full multi-layer Dynawall sampling may need further integration on Mac.
2. Liquid composite is screen-space approximation, not path-traced glass.
3. Caustics are a stable analytic pattern, not a photon simulation.
4. Material optics map into `GlassConfig` fields for the system backend; full optical parameters apply only on Liquid.
5. Physical device validation (especially Intel HD 4000) is still outstanding.

## Build (Mac)

```bash
swift build
# or
./scripts/build_app.sh
```
