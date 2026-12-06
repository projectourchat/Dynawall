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

## First-run setup
On every launch Dynawall checks which features are still off and, if any are, opens **Set up Dynawall**: start at login, control Music / Spotify /
browsers (Automation), audio-reactive wallpapers (Screen & System Audio Recording), now playing, lyrics, menu bar tint and smart pause.
**Enable all** switches everything on and triggers the macOS permission prompts one after another; **Enable later** closes it until the next
launch. Once everything is on it no longer appears. It can be opened any time from the menu bar: **Setup & Permissions…**.
macOS only asks about an app that is open, so Music / Spotify / browser permissions that are not granted yet show as "Ready" and are
requested the first time Dynawall talks to them. After allowing Screen & System Audio Recording, reopen Dynawall.

## Performance (Settings > Performance)
Built to stay near 0% CPU on Intel Macs and hold 60 fps when it does play.

- **Auto-optimizer.** Each picked video is analysed. If it is larger than the screen, above 60 fps, over-bitrate, 10-bit/HDR, or in a codec the Mac can't decode in hardware (ProRes, etc.), it is re-encoded once and cached in `~/Library/Application Support/Dynawall/Optimized/`: scaled to your screen's pixels (never upscaled), H.264 High 8-bit 4:2:0 (Quick Sync decode on every Intel Mac) or HEVC when hardware HEVC exists, bitrate = pixels x fps x bits-per-pixel, 2 s GOP, BT.709, no audio. Efficient files are played as they are. The old video keeps playing while a new one is encoding.
- **Quality presets.** Efficient (cap 1080p), Balanced (cap 1440p), Crisp (cap 4K). Always limited to the biggest connected screen.
- **Cutouts keep their transparency.** Foreground videos are checked by looking at real pixels (header flags are unreliable for ProRes 4444). The result is verified; if the encoder dropped the alpha it is thrown away. Order: HEVC with alpha, then ProRes 4444 at screen size, then the original. It never falls back to a format without alpha.
- **Foreground keying is baked in.** Remove black / green / blue is applied once during optimization and stored as HEVC-with-alpha, so no live Core Image filter runs at play time. If HEVC-with-alpha can't be written on the Mac, the old live filter is used.
- **Pauses when nobody can see it.** Per screen, when windows or a full-screen app cover the desktop; for everyone when the display sleeps, the Mac is locked, the screen saver runs, in Low Power Mode (default) or on battery (optional). Mods get `vw.paused = true` and system polling stops.
- **Less background work.** The menu bar tint sync (was a 1280x720 frame decode + JPEG + wallpaper change every second) now probes a 192x108 thumbnail every 5 s (configurable / off) and only updates the system wallpaper when the colour really changed, at most every 10 s. Glass-text backdrops refresh every 1.5 s by default (configurable). Empty layers (no widgets / mods / foreground) are hidden so the compositor doesn't blend them. The bottom video layer is opaque.

- **Smoother app, lighter glass.** Glass text and panels used a live blur (NSVisualEffectView), which WindowServer re-computes for every video frame; with several glass widgets this starves the rest of the UI. It now shows a blurred snapshot of the wallpaper that refreshes every few seconds (Settings > Performance, "Live blur" brings the old behaviour back). Settings writes are debounced, the font picker is built only when opened, imported-font CSS is cached, the audio FFT runs off the main thread, and now-playing polling is slower and no longer re-publishes the position every second.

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

### Rotation (X / Y / Z) without clipping
A mod lives in a box (its web view) and anything drawn outside the box is cut off. When a mod is rotated, Dynawall now makes the
box bigger around the same centre, so the rotated page fits. The mod's own layout size does not change.

- **User:** Settings > Mods > the mod > **Rotation**: X tilt, Y turn, Z spin (degrees), Depth (perspective), Extra room (px).
  The margin is automatic: (diagonal - short side) / 2, and 35 % more when X or Y is used. "Extra room" is added on top (the larger of the two wins).
- **Manifest default** (every key optional):
  `"rotation": {"x": 0, "y": 0, "z": 15, "perspective": 1000, "room": 0, "mode": "app"}`
- **`mode: "app"` (default):** Dynawall rotates the page for you (CSS transform on `<html>`, perspective, centre origin).
- **`mode: "mod"`:** the mod rotates itself. Dynawall only gives it room and the numbers. Set `room` in the manifest if the mod
  rotates by more than the user-set angles imply (e.g. an animation that spins on its own).
- **JS:** `dy.rotation` = `{x, y, z, perspective, mode}`, `dy.onRotation(fn)`, and `dy.stage` = `{width, height, margin}` (px).
- **CSS variables on `<html>`:** `--dy-rot-x`, `--dy-rot-y`, `--dy-rot-z` (deg), `--dy-perspective`, `--dy-stage-w`, `--dy-stage-h`, `--dy-stage-margin`.
- **Layout rule:** when a margin is active, the page's `<html>` is pinned to the mod's box (`--dy-stage-w` x `--dy-stage-h`) inside the bigger
  web view. Use `%` / the stage variables for sizes. `vw` / `vh` now measure the bigger web view, not the box.
- Mods with no rotation and no `room` behave exactly as before. Fill-screen mods get no extra room (the screen is the limit).

### Lyrics (`vw.lyrics`, `vw.lyric`)
Dynawall finds the lyrics of the song that `vw.media` reports (Apple Music, Spotify, YouTube / YouTube Music) from LRCLIB and hands
them to mods, so a mod needs no network access. Only title, artist, album and length are sent to lrclib.net; results (and misses) are
cached in `~/Library/Application Support/Dynawall/Lyrics/`. Switch it off, or adjust the timing, in Settings > Media > Lyrics.

- `vw.lyrics` is `null` or `{trackID, synced, instrumental, lines: [{t, text}], plain, source, offset}`. `t` is seconds from the start.
- `vw.lyric` is the line to show right now: `{synced, index, text, prev, next, start, end, progress}` (`progress` 0..1 inside the line).
  It follows `vw.media.position` and the user's timing offset by itself; read it from `requestAnimationFrame` or a timer.
  `synced: false` means plain lyrics only (or no timeline, e.g. a live stream): use `vw.lyrics.plain` / `vw.lyrics.lines`.
- `vw.onLyrics(fn)` runs when lyrics arrive, change or are cleared.
- Built-ins that use it: **Player Card** (previous / current / next line, options "Show lyrics" and "Show previous / next lyric line") and **Lyrics** (big line-by-line view).
- YouTube titles are cleaned before searching ("Artist, Guest - Artist – Song | Prod. X (Official Music Video) | Label" becomes Artist / Song), several readings
  are tried, then a free-text search. **Search for lyrics again** in Settings > Media forgets an earlier miss. Lines still work when the length is
  unknown (`estimated`).

### Animation speed
`requestAnimationFrame` in mods is capped to `vw.fps` (Settings > Performance > Mod animation speed: 15 / 30 / 60, default 30).
Draw from `requestAnimationFrame` as usual; no change is needed in a mod.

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
Vivaldi, Opera, Chromium or Safari (Firefox cannot be read). Sources are switched on/off in Settings > Media.

**Browsers.** Without any setup, play / pause is taken from the sound the browser makes (macOS 14.2+) and the timeline is counted
from the moment the video starts, so lyrics follow along (`estimated: true`; use Settings > Media > Timing if they are early or late, and it
drifts if you seek). For the exact position, duration, seeking and controls turn on *Allow JavaScript from Apple Events*: press
**Turn on browser scripting** in Settings > Media, or do it by hand (Chrome-family: View > Developer; Safari: Develop menu, or Safari Settings >
Developer, after enabling Safari Settings > Advanced > Show features for web developers). No network permission is needed:
the app downloads the artwork itself and hands it to the mod as a data URL.

```js
const m = vw.media;   // null when nothing is playing, otherwise:
// { source: "Spotify" | "Music" | "YouTube" | "YouTube Music",  app: "Spotify" | "Google Chrome" | ...,
//   kind: "audio" | "video",  title, artist (channel on YouTube), album,
//   playing, isAd,
//   position, duration (seconds, duration 0 = unknown/live), progress (0..1),   // position ticks live, read it every frame
//   trackID (changes with the track), url,
//   canControl, canSeek,
//   estimated (true when the browser blocks scripting: play/pause comes from the sound the browser makes and the
//              position is counted by Dynawall; duration is 0 and canControl is false until scripting is allowed),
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
