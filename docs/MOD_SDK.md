# Dynawall Mod SDK (.dymod, API v5)

A **.dymod** is a zip file. Anyone can make one with a text editor, no Swift and no Xcode:
drop it on **Settings > Mods** (or double-click it in Finder) and it works.

```
my.cool-clock/
  manifest.json     what it is, its options, what it may access
  scene.json        what to draw (declarative; optional if you have main.js)
  main.js           logic (optional): reacts to music, timers, network…
  anything else     images, fonts… referenced from the scene
```

Mods are drawn **natively** (SwiftUI/Canvas) so they use the system glass and almost no CPU. JavaScript runs in an
isolated engine: no DOM, no file access, no network unless the manifest asks for it and the user agrees.

## 5-minute start

```bash
python3 sdk/dymod new yourname.hello --template player   # templates: clock, player, lyrics, spectrum
python3 sdk/dymod link yourname.hello                    # shows up in Dynawall, edits apply live
# Dynawall > Settings > Developer > turn on Developer mode, then add the mod in Settings > Mods
python3 sdk/dymod pack yourname.hello                    # -> yourname.hello.dymod, send it to anyone
```
No terminal? **Settings > Developer** can create (from a template), link and reload mods, and shows the console.

## manifest.json

```json
{
  "id": "yourname.hello", "name": "Hello", "author": "you", "version": "1.0",
  "kind": "scene", "api": 5,
  "width": 380, "height": 130,
  "tick": 4,
  "permissions": ["audio"],
  "glass": "frosted",
  "options": [
    { "id": "accent", "label": "Accent", "type": "color", "default": "#FFFFFF" },
    { "id": "size",   "label": "Size",   "type": "number", "default": 20, "min": 8, "max": 80 },
    { "id": "mode",   "label": "Mode",   "type": "choice", "default": "a", "choices": ["a|Mode A", "b|Mode B"] }
  ]
}
```
| key | meaning |
|---|---|
| `kind` | must be `"scene"` |
| `api` | minimum runtime level (current **5**; `glow` needs **4**; materials / `glassRenderer` / advanced presets need **5**); older Dynawall refuses newer mods politely |
| `width`/`height`, `fill` | default size; `fill: true` = whole screen |
| `tick` | updates per second: `1` default (clocks), `4` timelines, `30` animation, `0` = only when data changes. Capped by Settings > Performance. Ticks stop automatically while the wallpaper is hidden |
| `scene` / `script` | file names, default `scene.json` / `main.js` |
| `options` | settings UI is generated for you. Types: `color number bool text choice font`; also `showIf`, `section` |
| `permissions` | see below |
| `glass` | default glass look (`frosted`, `bright`, `liquid`, `crystal`, `water`, `prismatic`, `smoked`, `iridescent`, or an object) |
| `glassRenderer` | API 5: `inherit` (default) · `system` · `liquid` · `none` — backend preference; user global disable always wins |
| `glow` | default **Deep Glow** look for the whole mod: `true`, a preset name or an object (see **Glow** below) |

### Permissions
| permission | allows | asks user on import |
|---|---|---|
| `audio` | `dy.audio` (live spectrum; needs an audio source in Settings > Audio) | no |
| `systemMetrics` | `dy.system` (cpu, memory, battery, trash) | no |
| `network` | `dy.http` | yes |
| `media.control` | `dy.player` (play, pause, next, seek) | yes |
| `apps` | `dy.apps` (installed / running apps, icons, Dock badges) | yes |
| `apps.control` | `dy.apps.open / hide` | yes |
| `lyrics.write` | change lyrics / timing for every mod | yes |
| `bus` | message other mods | yes |

Reading media and lyrics (`dy.media`, `dy.lyric`) needs no permission.

## scene.json

A tree of nodes. Any string starting with **`=`** is a JavaScript expression evaluated against `dy`:

```json
{ "type": "text", "text": "=media?.title ?? 'Nothing playing'", "size": "=options.size", "color": "=options.accent" }
```
Inside expressions `media`, `lyric`, `options`, `audio`, `time`, `size`, `vars`… are `dy.*` directly, plus the helpers
`fmt(date, "HH:mm")`, `fmtTime(seconds)`, `clamp`, `lerp`, `map`, `hsl`, `rgba`, `mix`, `pad2`.
`media` is `null` when nothing plays — use `media?.title`. A failing expression just leaves that key unset and logs to the console.

**Structure keys (any node):** `"when": "=expr"` (node is skipped when falsy). `when` also works in the tree a `dy.render` returns (`when: cond`).
**Loops:** `{ "type": "for", "in": "=list or a number", "as": "item", "index": "i", "children": [ … ] }` expands to its children once per item (max 512).

### Node types
| type | keys |
|---|---|
| `stack` / `hstack` / `vstack` / `zstack` | `spacing`, `align` (`start center end`; zstack also `topLeading`…), `dir` (`h v z`, for `stack`), `children` |
| `text` | `text size color weight glassText` (`thin … black`) `design` (`rounded serif mono`) `font` (imported family) `digits` `textAlign` `lines` `minScale` `tracking` |
| `image` | `src` (a file in the mod, or `=media?.artwork`), `fit` (`fill`/`fit`), `tint`, `placeholder` |
| `shape` | `shape` (`rect circle ellipse capsule`), `fill`, `gradient` ([colors]) + `angle`, `stroke`, `lineWidth`, `radius` |
| `bars` | `values` (0…1 list), `color gap radius minHeight`, `mode` (`bottom`/`center`) — the efficient audio visualizer |
| `progress` | `value` 0…1, `color track thickness`, `style` (`line`/`wave`), `amplitude wavelength phase` |
| `graph` | realtime graph: `values` (one line) or `series: [{values, color, style}]` (up to 8), `style` (`line area step bars`), `color lineWidth`, `min max` (auto when missing), `phase` 0…1 (smooth sliding), `grid` (guide lines), `gridColor`, `smooth`, `dot`, `fillOpacity`. Give it `w` and `h` |
| `gauge` | `value` 0…1, `style` (`arc` 270° / `ring`), `color track thickness`. Give it `w` and `h` |
| `canvas` | `ops` list (below), `unit` (`px`/`norm`) — free drawing |
| `spacer` | pushes siblings apart |

**Style keys (any node):** `w h fillW fillH pad padX padY bg radius glass glow opacity rotate scale x y blur shadow shadowBlur`.
`glass` draws a system glass panel behind the node (see **Glass** below).

**Canvas ops:** `rect{x,y,w,h,r,fill,stroke,lw,a}`, `circle{x,y,r,…}`, `line{x1,y1,x2,y2,stroke,lw}`, `poly{points:[[x,y]…],closed,fill,stroke,lw}`, `text{x,y,text,size,color,weight,align}` (max 4000 ops).

## main.js

Global `dy` (typings: `sdk/dy.d.ts`; add `// @ts-check` for autocomplete). Set `dy.render` to build the scene in code, or just
react to events and let `scene.json` draw (use `dy.set("key", v)` → `vars.key` in expressions).

```js
dy.render = () => ({ type: "text", text: dy.lyric?.text ?? dy.lyricPlaceholder, size: 30 });
dy.on("track", m => console.log("now playing", m.title));
setInterval(() => dy.set("n", (dy.vars.n || 0) + 1), 1000);
```

### Data
`dy.options` · `dy.size` · `dy.time` · `dy.paused` · `dy.media` `{title artist album playing position duration progress rate artwork color trackID …}`
(`position` is live, extrapolated each tick) · `dy.lyric` `{text prev next index progress start end synced}` · `dy.lyrics` · `dy.lyricsState` · `dy.lyricPlaceholder` ·
`dy.audio` `{bands[64] level bass mid treble}` (permission `audio`) · `dy.system` (permission `systemMetrics`).

### Events (`dy.on(name, fn)` → returns an unsubscribe function)
`ready` · `tick` · `media` · `track` · `play` · `pause` · `seek` · `lyrics` · `lyricsState` · `line` · `options` · `paused`.
Filters change what **your** mod sees: `dy.filter("position" | "media" | "lyric" | "lyrics", (v, media) => newV)`.

### Utilities
`dy.storage.get/set/remove/all/clear` (saved per mod, survives restarts) · `setTimeout/setInterval/clear*` ·
`dy.http.get/post` (promises; permission `network`) · `dy.player.*` (permission `media.control`) ·
`dy.bus.publish/subscribe` (permission `bus`, 64 KB JSON messages) · `console.log/warn/error` → Settings > Developer.

### Realtime graphs: `dy.system.history`, `dy.series`, `graph`, `gauge`
`graph` draws numbers you give it; Dynawall keeps the history so a graph is full the moment the mod starts.

```js
// system: needs "systemMetrics". One value per second, the last 120 seconds, oldest first.
dy.system.history.cpu      // number[]   (also .memory, .battery)
dy.systemPhase             // 0…1 between two samples: pass it to the graph's "phase" so the line slides instead of jumping

dy.render = () => ({ type: "graph", w: 300, h: 80, style: "area", min: 0, max: 100, grid: 2, smooth: true,
                     phase: dy.systemPhase, values: dy.system.history.cpu });

// your own numbers (network speed, a stock, anything): a rolling buffer
const net = dy.series("net", { size: 60, interval: 1000 });   // same name = same series
net.push(42);  net.values();  net.padded();  net.last();  net.min(); net.max(); net.avg(); net.phase();
dy.series.sample("temp", () => readTemp(), 2000);              // pushes fn() every 2 s
```
Use `tick: 10` (or more) for a smooth slide, `tick: 1` is enough if you do not use `phase`. Several lines in one graph: `series: [{values, color}, ...]`.
A glowing graph (`glow`) is redone every time it changes; put the glow on a small graph or lower the tick.

### Apps: `dy.apps` (permission `apps`)
Basic, honest information about **any** app, so a mod can show WhatsApp, Discord, Spotify or anything else the same way.
macOS has no public way to read another app's messages, so Dynawall shows what the system shows: icon, name, running / active
state and the **Dock badge** (the unread count). Spotify, Music and browsers also carry the track (`nowPlaying`).

```js
const d = dy.apps.get("discord");   // short name, name or bundle id ("com.hnc.Discord"). Never null.
// { id, name, installed, running, active, hidden, badge: "3" | null, unread: 3, icon: "@app:com.hnc.Discord",
//   nowPlaying: DyMedia | null, details: {...} | null, known }
{ type: "image", src: d.icon, w: 44, h: 44 }              // the real app icon, also when the app is not running
dy.apps.list();  dy.apps.running();  dy.apps.active;      // in front right now
dy.apps.known();                                          // short names: whatsapp discord spotify telegram slack signal messages mail music safari chrome …
dy.apps.onChange(list => { /* an app opened, closed or came to the front, or a badge changed */ });
dy.apps.open("whatsapp");  dy.apps.hide("discord");       // permission "apps.control"
```
* **Badges** need macOS *Accessibility* (Settings > Mods > the mod > "Allow unread badges"). Without it `badge` is `null` and
  `dy.apps.badgeAccess` is `false`; everything else works.
* Not running apps are listed (with icon) when they are installed and well known. Any other app: ask for it by bundle id.
* Native developers can add facts for one app with an `AppDetailProvider` (`AppMonitor.detailProviders`); they appear in `details`.
* Cost: nothing runs unless a mod with `apps` is on screen; updates come from system notifications, badges are read every 5 s and not while paused.

### Ports (same as the old API, now in scene mods)
`dy.ports.media` (`setLocalOffset`, `override`), `dy.ports.lyrics` (`lineAt`, `parseLRC`, `provide`, `setOffset`, `clear`, `retry`, `registerProvider`), `dy.ports.bus`.
Without `lyrics.write`, `provide()` only changes your own mod.

## Glass (Universal Glass Engine)
Dynawall has two glass backends that share one material model:

1. **System Frosted Glass** — `NSVisualEffectView` / WindowServer single-pass backdrop (default, works on every supported Mac).
2. **Dynawall Liquid Engine** — custom Metal screen-space optics (refraction, Fresnel, dispersion, fluid, caustics). Selected in **Settings → Performance → Glass Rendering**. Falls back to system when Metal is unavailable.

Mods inherit the **global** renderer by default. Per-mod override: manifest `glassRenderer` or Settings → Mods → *Glass renderer*.

### Node / manifest `glass`
* `"glass": true` on any node: panel behind it. `"glassText": true` on a `text` node: letters filled with glass.
* `true` follows the glass look the **user** picked for the mod in Settings > Mods. If they set glass to Off, nothing is drawn.
* Style names: `frosted` · `bright` · `liquid` · `crystal` · `water` · `prismatic` · `smoked` · `iridescent`.
* Object form (shared fields): `{ "style", "blur", "tint", "tintOpacity", "corner", "border", "highlight", "glow", "panel" }`.
* Budget: at most 12 glass nodes per mod; prefer one panel over many.

### API 5 material containers
A material description can be used as `glass` or as a `type: "material"` container:

```json
{
  "type": "material",
  "material": {
    "type": "liquidGlass",
    "preset": "crystal",
    "optics": { "ior": 1.55, "refraction": 0.85, "dispersion": 0.12, "fresnel": 0.95, "thickness": 0.8 },
    "surface": { "roughness": 0.08, "radius": 22 },
    "lighting": { "specular": 0.9, "caustics": false, "edgeLight": 0.8 },
    "animation": { "enabled": true, "speed": 0.4, "fluidIntensity": 0.2 }
  },
  "children": [
    { "type": "text", "text": "DYNAWALL", "size": 24, "color": "#FFFFFF" }
  ]
}
```

Supported children: text, images, shapes, bars, progress, graphs, gauges, stacks, and other containers. The material applies to the container; children do not each need their own renderer.

### JavaScript: `dy.materials` (API 5)
```js
// Build a material object
const mat = dy.materials.create({ preset: "liquid", refraction: 0.7, dispersion: 0.15 });

// Or wrap children
return dy.materials.container(
  { preset: "water", fluidIntensity: 0.4, caustics: true },
  [
    { type: "text", text: dy.fmt(dy.time, "HH:mm"), size: 42, color: "#fff" }
  ]
);
```
`dy.materials.presets()` lists known preset names. No raw Metal / GPU objects are exposed to scripts.

### Compatibility
* API 4 mods keep working unchanged (`glass: true` / `"liquid"` / objects without materials).
* Advanced presets and Liquid optics require a Mac where the Liquid Engine initialised; otherwise system glass is used automatically.

## Glow (Deep Glow, api 4)
Any node can glow, with one property, like `glass`. Dynawall renders a physically inspired HDR bloom on the GPU (Metal):
linear-light threshold with a soft knee, a Karis-averaged 13-tap downsample pyramid, additive 9-tap tent upsampling (which
gives the inverse-square falloff of real light), then optional chromatic aberration, lens dirt, ACES / Reinhard-Jodie tone
mapping and dithering. The halo is drawn above the node and never touches the crisp text or shapes.

```json
{ "type": "text", "text": "12:00", "size": 80, "glow": "neon" }
{ "type": "shape", "shape": "capsule", "fill": "#44CCFF", "w": 200, "h": 12,
  "glow": { "preset": "cinematic", "radius": 40, "tint": "#66DDFF", "anamorphic": 0.8 } }
{ "type": "text", "text": "=media?.title", "glow": "=options.glow ? 'soft' : false" }
```
* `true` follows the look the **user** (Settings > Mods > Glow) or the manifest `glow` default chose for the mod; if they
  switched it off, nothing glows. A preset name (`soft neon cinematic streak dreamy`) or an object is **your** look.
* Put `"glow": "soft"` in manifest.json to make the whole mod glow by default; the user can tune or switch it off per mod.
* Object keys (all optional, `preset` is the starting point): `threshold` 0…1.5 (linear luminance, default 0.35) ·
  `knee` 0…1 · `intensity` 0…8 (0 = off) · `radius` 2…200 **points** (so 1x and 2x screens match) · `falloff` 0…1
  (0.5 = inverse-square, lower = hazier, higher = tighter) · `anamorphic` -1…1 (horizontal / vertical streak) ·
  `chroma` 0…1 · `dirt` 0…1 · `tint` colour · `tone` `aces`/`reinhard` · `blend` `add`/`screen`.
* Only things brighter than `threshold` glow, so a dim colour needs a lower `threshold` (or a higher `intensity`).
* Budget: at most 4 glowing nodes per mod (each is a Metal layer); extra ones draw plain. Prefer one `glow` on a container.
* Cost: nothing runs while the node is unchanged. When it changes, the glow is redone in the same frame as the node
  (Settings > Performance > *Glow follows fast motion*, on by default), so a halo never trails behind a fast-moving
  object. With that switched off it is redone at most as often as *Mod animation speed*. Users can also pick the glow
  quality or switch every glow off there.
* Glass inside a glowing node is not part of the glow (system glass cannot be captured); its text glows in `color`.

## Efficiency rules (why mods stay cheap)
* JavaScript runs on its own thread per mod: a slow or stuck mod can never freeze the wallpaper.
* Data is pushed only when it changes; `tick` decides how often the script runs. Pick the lowest that looks right.
* The scene is only redrawn when the tree actually changed. Prefer `bars`/`progress`/`canvas` over hundreds of nodes.
* Keep `values`/`ops` small; ease values in JS between frames instead of raising `tick`.
* A glowing node that changes every tick is re-rasterised every tick. Put `glow` on the part that is bright, not on a big container that animates.

## Sharing
`dymod pack` writes `<id>.dymod`. Importing validates the manifest, strips symlinks, caps size (5000 files / 200 MB) and asks about permissions.
Re-importing the same `id` updates the mod in place. Old HTML/WKWebView mods (`vwmod`) are not rendered any more and are refused with an explanation.

## Not (yet) in scene mods
The 3D X/Y rotation controls apply to native mods; scene nodes have `rotate` (in-plane). Glass cannot fill `bars`, `canvas` or `shape` yet.
