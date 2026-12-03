# VideoWallpaper (macOS 11+)

Layer stack, bottom to top:
1. Background video (looping, muted)
2. Built-in widgets (clock, date, text)
3. **Mods set to "Behind subject"** (HTML/JS, rendered in a transparent web view)
4. Foreground video (with alpha) - the "subject" that gives the depth effect
5. **Mods set to "In front of subject"**

## Build
- GitHub: push to GitHub (or open a pull request). The **Build macOS app** workflow builds an unsigned universal app for Apple silicon and Intel, then uploads `VideoWallpaper-macOS-universal` in the Actions run.
- Local: `./scripts/build_app.sh` on macOS with Xcode installed.
- Unsigned app: right-click > Open, or `xattr -cr VideoWallpaper.app`.

The CI artifact is ad-hoc signed for testing, not Developer ID signed or notarized. macOS may require you to right-click the app and choose **Open** on first launch.

## Foreground video
H.264 MP4 has no transparency. Use HEVC with alpha (.mov) or ProRes 4444.

## Mods
Import via Settings > Mods (button, or drag a `.zip` / `.vwmod` / folder onto the tab).
Mods live in `~/Library/Application Support/VideoWallpaper/Mods/<id>/`.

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

### JavaScript API (`window.vw`)
- `vw.options` - current option values; `vw.onOptionChanged(fn)`
- `vw.system` - `{cpu, memory, battery, charging}` (percent, updated every second); `vw.onUpdate(fn)`
- `vw.time` - current `Date`
- `vw.paused` - true while the wallpaper is paused (skip drawing when set)

Keep the page background transparent. Two sample mods are included (Neon HUD Clock, Particle Field).
