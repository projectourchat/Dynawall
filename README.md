# Dynawall (macOS 11+)
By **Neoblizz7x**.


Layer stack, bottom to top:
1. Background video (looping, muted)
2. Built-in widgets (clock, date, text)
3. **Mods set to "Behind subject"** (HTML/JS, rendered in a transparent web view)
4. Foreground video (with alpha) - the "subject" that gives the depth effect
5. **Mods set to "In front of subject"**

## Build
- GitHub: push, then download the `Dynawall` artifact from the Actions tab.
- Local: `bash scripts/build_app.sh` (Intel x86_64 build) (Xcode / Swift 5.5+).
- Unsigned app: right-click > Open, or `xattr -cr Dynawall.app`.

## Foreground video
H.264 MP4 has no transparency. Use HEVC with alpha (.mov) or ProRes 4444.

## Mods
Import via Settings > Mods (button, or drag a `.dymod` / `.vwmod` / `.zip` / folder onto the tab).
Share a mod with **Export…** next to it in the library: it writes a `.dymod` (a zip with `manifest.json` at its root). `.vwmod` files from VideoWallpaper keep importing.
Mods live in `~/Library/Application Support/Dynawall/Mods/<id>/`.

```
my-mod/
  manifest.json
  index.html   (+ any js/css/images/fonts)
```

manifest.json:
```json
{
  "id": "my.cool-mod", "name": "Cool Mod", "author": "you", "version": "1.0",
  "entry": "index.html", "width": 400, "height": 300,
  "permissions": [],
  "options": [
    {"id": "accent", "label": "Accent", "type": "color",  "default": "#00E5FF"},
    {"id": "speed",  "label": "Speed",  "type": "number", "default": 1, "min": 0, "max": 5},
    {"id": "show",   "label": "Show",   "type": "bool",   "default": true},
    {"id": "title",  "label": "Title",  "type": "text",   "default": "Hi"}
  ]
}
```
Option types: `color`, `number`, `bool`, `text`. The settings UI is generated from them.
`permissions: ["network"]` allows internet access (asks the user on import); otherwise http(s) is blocked.

### JavaScript API (`window.dy`)
`window.dy` is the Dynawall name. `window.vw` is the same object and stays for old mods, so every example below works with either (`dy.media`, `vw.media`, ...). New mods should use `dy`.

- `vw.options` - current option values; `vw.onOptionChanged(fn)`
- `vw.system` - `{cpu, memory, battery, charging}` (percent, updated every second); `vw.onUpdate(fn)`
- `vw.time` - current `Date`
- `vw.paused` - true while the wallpaper is paused (skip drawing when set)
- `vw.media` - what is playing right now, or `null`. See **Media API** below.
- `vw.player` / `vw.onMedia(fn)` - playback control and change events. See **Media API** below.
- `vw.audio` - `{bands[64], wave[64], level, bass, mid, treble}` (0..1) from the audio source chosen in Settings > Audio, or `null`; `vw.onAudio(fn)`
- `vw.system.trashItems / trashBytes` - Trash stats (needs Full Disk Access)

Manifest extras: `"fill": true` makes a mod fill the whole screen by default.
Layers: Background (above the background video, below widgets), Behind subject, In front.

### Audio source
Settings > Audio: all system audio, one app, or the default input device.
System / per-app capture uses ScreenCaptureKit (macOS 13+, Screen Recording permission).
On older macOS use a virtual device such as BlackHole and pick "Input device".

Keep the page background transparent. Two sample mods are included (Neon HUD Clock, Particle Field).


## Mask Studio
Menu bar icon > Mask Studio... (or the button under the foreground picker).
Open a video, mask out the subject, then Export: the result is saved as HEVC-with-alpha (or ProRes 4444) in
`~/Library/Application Support/Dynawall/Cutouts/` and set as the foreground automatically.

- Auto subject: People (macOS 12+) or Any subject (macOS 14+), using Apple's Vision framework.
- Shapes: Keep (add) and Cut out (subtract) polygons with keyframes; shapes morph between keyframes.
- Refine: feather, expand/shrink, invert. View: zoom/pan, checker/colour backgrounds, matte view.
- Trim in/out, and save/open projects (`.dymask`; old `.vwmask` still opens).

### Mask Studio controls
- Drawing: click to place points. The shape stays open until you click its **first point again** (it lights up when you hover it). Nothing joins automatically. Delete or Cmd-Z removes the last point, Esc discards the shape.
- Drag and drop a video (`.mp4 .mov .m4v`) or a `.dymask` / `.vwmask` project onto the canvas to open it.
- Shortcuts: Cmd-Z / Shift-Cmd-Z undo/redo, Cmd-C/X/V/D copy/cut/paste/duplicate, Delete, Tab (next shape), Option+arrows nudge (Shift = bigger), Cmd-O / Shift-Cmd-O / Cmd-S open video / open project / save, Cmd-+ / Cmd-- / Cmd-0 zoom and fit, V edit, P draw, H hand, K keyframe, I / O trim in/out, Space play, Left/Right frame (Shift = 10), Home/End.

## Fonts
Settings > Fonts: import `.ttf` / `.otf` / `.ttc` files (button, or drop them on the Fonts or Mods tab). They are copied to
`~/Library/Application Support/Dynawall/Fonts`, registered at every launch, and offered in the Font picker of the
built-in clock / date / text widgets and in every mod's `font` option. Imported fonts are also injected into each mod's page
as `@font-face`, so a mod can simply use `font-family: "Family Name"`.

Mod manifests can ask for fonts:
```json
{ "fonts": ["Orbitron"],
  "options": [{"id": "font", "label": "Font", "type": "font", "default": ""}] }
```
If a listed family is missing when the mod is imported, the app offers to import the font files. `vw.fonts` lists the imported families.

## Glass
Every built-in widget and every mod has a Glass section: **Frosted**, **Bright frosted** and **Liquid**. The glass is on the
letters and symbols themselves (blurred wallpaper, tint, a light rim on the upper-left edges and a dark rim on the lower-right).
Controls: blur, tint, tint amount, highlight, edge (Liquid also has glow). "Also show a glass panel behind" is off by default.

Mods: the app marks every HTML element that holds text and paints that text with a live, blurred picture of the wallpaper behind
the mod. Canvas and SVG drawings are not text, so they are not changed; a mod can read the same data itself, because the page gets
`dy.glass` (settings or `null`) and the CSS variables `--dy-tint` (the old `--vw-tint` etc. are still set too), `--dy-rim`, `--dy-edge`, `--dy-sheen`, `--dy-backdrop`,
`--dy-bd-size`, `--dy-bd-pos` on `<html>` (use `background-attachment: fixed` with `--dy-backdrop`). A manifest can set a
default look with `"glass": "liquid"` or `"glass": {"style": "bright", "highlight": 0.8}`. Keep the mod's own background
transparent. Glass text also works for fill-screen mods; only the optional panel is skipped there.


## Media API (player cards)
Reads whatever is playing in **Apple Music**, **Spotify**, and **YouTube / YouTube Music** tabs in Chrome, Brave, Edge, Arc,
Vivaldi, Opera, Chromium or Safari. Sources are switched on/off in Settings > Media. No network permission is needed:
the app downloads the artwork itself and hands it to the mod as a data URL.

```js
const m = vw.media;   // null when nothing is playing, otherwise:
// { source: "Spotify" | "Music" | "YouTube" | "YouTube Music",  app: "Spotify" | "Google Chrome" | ...,
//   kind: "audio" | "video",  title, artist (channel on YouTube), album,
//   playing, isAd,
//   position, duration (seconds, duration 0 = unknown/live), progress (0..1),   // position ticks live, read it every frame
//   trackID (changes with the track), url,
//   canControl, canSeek,
//   artwork (data:image/jpeg URL or null while loading), color ("#RRGGBB" from the artwork), artworkAspect (1 = square, ~1.78 = video thumbnail) }

vw.onMedia(m => { /* track, play/pause or artwork changed. Not called for position ticks. m may be null */ });
```

Control needs `"permissions": ["media.control"]` in the manifest (the user is asked on import). Without it these return `false`:
```js
vw.player.toggle();  vw.player.play();  vw.player.pause();
vw.player.next();    vw.player.previous();
vw.player.seek(90);  // seconds
```
Note: the wallpaper sits under the desktop icons and ignores the mouse, so mods can't have clickable buttons. Use the API from
timers, keyboard-less automation, or the menu bar items (Play / Pause, Next, Previous). Reading `vw.media` needs no permission.

Minimal player card:
```html
<img id="art"><b id="t"></b> <i id="a"></i> <progress id="p" max="1"></progress>
<script>
function draw(){ const m = vw.media; if(!m) return;
  art.src = m.artwork || ""; t.textContent = m.title; a.textContent = m.artist; }
vw.onMedia(draw); draw();
(function tick(){ requestAnimationFrame(tick); const m = vw.media; if(m) p.value = m.progress; })();
</script>
```
A full example ships as **Player Card** (`vw.player-card`).

### Setup notes
- Apple Music / Spotify: macOS asks once for Automation permission. Spotify ads report `isAd: true`.
- Browsers: for play state, timeline and controls, enable **Allow JavaScript from Apple Events**
  (Chrome-family: View > Developer; Safari: Develop menu, which is enabled in Settings > Advanced). Without it the app still sees the
  YouTube tab (title, thumbnail) but reports `playing: false`, `canControl: false` and no timeline. Firefox has no scripting interface and is not supported.
- Only tabs on `youtube.com/watch`, `/shorts`, `/live` and `music.youtube.com` are read. Nothing else in the browser is touched.

### Adding another source
Implement `MediaProvider` (`NowPlayingMonitor.swift`): `fetch()` returns candidates, `artwork(_:)` returns an image, `perform(_:on:)` runs commands.
Add the instance to `NowPlayingMonitor.providers`, and it shows up in Settings > Media and in `vw.media` automatically.


---
Dynawall, created by Neoblizz7x. (New mod exports are `.dymod` and new Mask Studio saves are `.dymask`. The old `.vwmod` / `.vwmask` files still open, and the mod API keeps its `vw` name, so existing mods keep working.)
