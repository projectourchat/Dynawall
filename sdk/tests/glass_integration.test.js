// Static integration guards for the Swift-side universal glass pipeline.
// Usage: node sdk/tests/glass_integration.test.js
const fs = require('fs');
const path = require('path');
const read = p => fs.readFileSync(path.join(__dirname, '../../Sources/Dynawall', p), 'utf8');
const scene = read('ModScene.swift');
const modView = read('ModWebView.swift');
const glass = read('Glass.swift');
const engine = read('LiquidGlassEngine.swift');
const renderer = read('GlassRenderer.swift');
function has(source, pattern, message) {
  if (!pattern.test(source)) throw new Error(message);
}
has(modView, /inst\.glassRenderer\s*\?\?\s*mod\.manifest\.glassRenderer\s*\?\?\s*\.inherit/, 'instance/manifest renderer preference is not propagated');
has(modView, /inst\.glass\s*\?\?\s*mod\.manifest\.glass/, 'manifest glass default is not propagated');
has(scene, /glassRendererPreference:\s*glassRendererPreference/, 'scene environment does not receive renderer preference');
has(scene, /env\.glassRendererPreference/, 'scene renderer does not consume renderer preference');
has(glass, /struct GlassBackground[\s\S]*UnifiedGlassBackground\(material:\s*cfg/, 'legacy panel entry point bypasses universal resolver');
has(glass, /settingsStore\.glass\.enabled[\s\S]*settingsStore\.glass\.renderer\s*==\s*\.none/, 'global disable is not observed by shared glass view');
has(engine, /mat\.opticalIOR/, 'IOR override is not consumed by Metal renderer');
has(engine, /mat\.opticalDispersion/, 'dispersion override is not consumed by Metal renderer');
has(engine, /mat\.opticalFluidIntensity/, 'fluid override is not consumed by Metal renderer');
has(engine, /updateFromView\(root, rect:\s*rect, scale:\s*scale\)/, 'window backdrop capture is not connected to frame rendering');
has(engine, /ml\.drawableSize\s*=\s*CGSize/, 'drawable size is not matched to internal render size');
has(engine, /scheduleDrawFrame\(\)/, 'display-link callbacks are not coalesced');
has(renderer, /global\.renderer == \.liquid && global\.enableAutomaticFallback/, 'global liquid fallback resolution is missing');
console.log('glass_integration.test.js: all passed');
