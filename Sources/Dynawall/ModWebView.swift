// Dynawall · by Neoblizz7x
import SwiftUI
import WebKit
import Combine

enum ModAPI {
    /// Injected into every mod before its own scripts run.
    static let js = #"""
    (function(){
      const L = {opt: [], sys: [], aud: [], med: [], rot: [], lyr: []};
      let lastMedia = 'null', lastShape = 'null';
      const fireMedia = () => L.med.forEach(f => { try { f(window.vw.media); } catch (e) { console.error(e); } });
      const ok = () => window.vw.permissions.indexOf('media.control') >= 0;
      const setVar = (st, k, v) => { st.setProperty('--vw-' + k, v); st.setProperty('--dy-' + k, v); };
      const send = (c, a) => {
        try { window.webkit.messageHandlers.vw.postMessage({t: 'media', c: c, a: a === undefined ? null : a}); return true; }
        catch (e) { return false; }
      };
      // Caps requestAnimationFrame to vw.fps (Settings > Performance), so a mod that draws 60 times a second
      // does not keep an Intel GPU busy. All callbacks of one frame share one decision.
      const raf0 = window.requestAnimationFrame.bind(window), caf0 = window.cancelAnimationFrame.bind(window);
      const rafLive = new Map();
      let rafSeq = 0, gateT = -1, gateOpen = true, lastFire = 0;
      window.requestAnimationFrame = cb => {
        const id = ++rafSeq;
        const step = t => {
          if (!rafLive.has(id)) return;
          if (t !== gateT) {
            gateT = t;
            const f = (window.vw && window.vw.fps) || 30;
            gateOpen = f >= 59 || t - lastFire >= 1000 / f - 2;
            if (gateOpen) lastFire = t;
          }
          if (gateOpen) { rafLive.delete(id); try { cb(t); } catch (e) { console.error(e); } }
          else rafLive.set(id, raf0(step));
        };
        rafLive.set(id, raf0(step));
        return id;
      };
      window.cancelAnimationFrame = id => { const r = rafLive.get(id); rafLive.delete(id); if (r !== undefined) caf0(r); };
      window.vw = {
        fps: 30,
        options: {},
        permissions: [],
        system: {cpu: 0, memory: 0, battery: null, charging: false},
        paused: false,
        audio: null,
        _media: null, _mediaAt: 0, _art: null,
        get time() { return new Date(); },
        get media() {
          const m = this._media;
          if (!m) return null;
          let p = m.position;
          if (m.playing) { p += (Date.now() - this._mediaAt) / 1000; if (m.duration > 0) p = Math.min(m.duration, p); }
          const a = this._art && this._art.id === m.trackID ? this._art : null;
          return {source: m.source, app: m.app, kind: m.kind, title: m.title, artist: m.artist, album: m.album,
                  playing: m.playing, duration: m.duration, position: p, progress: m.duration > 0 ? p / m.duration : 0,
                  trackID: m.trackID, url: m.url, canControl: m.canControl, canSeek: m.canSeek, isAd: m.isAd, estimated: !!m.estimated,
                  artwork: a ? a.url : null, color: a ? a.color : null, artworkAspect: a ? a.aspect : 1};
        },
        // Playback control. Needs "media.control" in the manifest permissions; returns false if it was not granted.
        player: {
          get allowed() { return ok(); },
          play() { return ok() && send('play'); },
          pause() { return ok() && send('pause'); },
          toggle() { return ok() && send('toggle'); },
          next() { return ok() && send('next'); },
          previous() { return ok() && send('previous'); },
          seek(sec) { return ok() && isFinite(sec) && send('seek', Math.max(0, +sec)); }
        },
        // Called when the track, play state or artwork changes (not on every position tick).
        onMedia(f) { L.med.push(f); },
        _artwork(a) { this._art = a || null; fireMedia(); },
        // Lyrics of the playing song (found by Dynawall, no network access needed in the mod):
        //   vw.lyrics = null | {trackID, synced, instrumental, lines: [{t, text}], plain, source, offset}
        //   vw.lyric  = null | {synced, index, text, prev, next, start, end, progress}  (the line to show right now)
        //   vw.onLyrics(fn)  called when lyrics arrive or change (fn gets vw.lyrics)
        lyrics: null, _lyOff: 0,
        get lyric() {
          const l = this.lyrics, m = this.media;
          if (!l || !m || l.trackID !== m.trackID) return null;
          if (!l.synced || !l.lines.length) return {synced: false, index: -1, text: '', prev: '', next: '', start: 0, end: 0, progress: 0};
          const ls = l.lines, p = m.position + this._lyOff;
          let lo = 0, hi = ls.length - 1, i = -1;
          while (lo <= hi) { const mid = (lo + hi) >> 1; if (ls[mid].t <= p) { i = mid; lo = mid + 1; } else hi = mid - 1; }
          const cur = i >= 0 ? ls[i] : null, nx = ls[i + 1] || null;
          const start = cur ? cur.t : 0, end = nx ? nx.t : (m.duration > start ? m.duration : start + 5);
          return {synced: true, index: i, text: cur ? cur.text : '', prev: i > 0 ? ls[i - 1].text : '', next: nx ? nx.text : '',
                  start: start, end: end, progress: Math.max(0, Math.min(1, (p - start) / Math.max(0.01, end - start)))};
        },
        onLyrics(f) { L.lyr.push(f); },
        _lyrics(l, off) {
          this.lyrics = l ? Object.assign({offset: off || 0}, l) : null; this._lyOff = +off || 0;
          L.lyr.forEach(f => { try { f(this.lyrics); } catch (e) { console.error(e); } });
        },
        onOptionChanged(f) { L.opt.push(f); },
        onUpdate(f) { L.sys.push(f); },
        onAudio(f) { L.aud.push(f); },
        _audio(a) {
          this.audio = a ? {bands: a.b, wave: a.w, level: a.l, bass: a.ba, mid: a.m, treble: a.t} : null;
          L.aud.forEach(f => f(this.audio));
        },
        glass: null, fonts: [],
        // Rotation (degrees) chosen in Settings or the manifest, and the box the page lives in.
        // The web view is bigger than `stage` by `margin` px on every side, so rotated content is not cut off.
        rotation: {x: 0, y: 0, z: 0, perspective: 1000, mode: 'app'},
        stage: {width: 0, height: 0, margin: 0},
        onRotation(f) { L.rot.push(f); },
        _setRotation(r, st) {
          this.rotation = r; this.stage = st;
          const root = document.documentElement; if (!root) return;
          const s = root.style;
          setVar(s, 'rot-x', r.x + 'deg'); setVar(s, 'rot-y', r.y + 'deg'); setVar(s, 'rot-z', r.z + 'deg');
          setVar(s, 'perspective', r.perspective + 'px');
          setVar(s, 'stage-margin', st.margin + 'px'); setVar(s, 'stage-w', st.width + 'px'); setVar(s, 'stage-h', st.height + 'px');
          const ID = 'dy-stage-style';
          let el = document.getElementById(ID);
          const rotated = r.mode !== 'mod' && (r.x || r.y || r.z);
          if (st.margin > 0 || rotated) {
            if (!el) { el = document.createElement('style'); el.id = ID; root.appendChild(el); }
            el.textContent = 'html{position:absolute !important;left:' + st.margin + 'px;top:' + st.margin + 'px;width:' + st.width +
              'px;height:' + st.height + 'px;margin:0 !important;overflow:hidden !important;' +
              (rotated ? 'transform-origin:50% 50%;transform:perspective(' + r.perspective + 'px) rotateX(' + r.x + 'deg) rotateY(' + r.y + 'deg) rotateZ(' + r.z + 'deg);' : '') + '}';
          } else if (el) { el.remove(); }
          L.rot.forEach(f => { try { f(r); } catch (e) { console.error(e); } });
        },
        _setGlass(g) {
          this.glass = g;
          const r = document.documentElement; if (!r) return;
          const s = r.style;
          if (g) {
            const h = (g.tint || '#FFFFFF').replace('#', '');
            const n = parseInt(h, 16) || 0xFFFFFF;
            setVar(s, 'radius', g.corner + 'px');
            setVar(s, 'glass', g.style);
            setVar(s, 'tint', 'rgba(' + ((n >> 16) & 255) + ',' + ((n >> 8) & 255) + ',' + (n & 255) + ',' + g.tintOpacity + ')');
            setVar(s, 'rim', 'rgba(255,255,255,' + Math.min(1, (g.style === 'frosted' ? 0.5 : 0.95) * g.highlight * (0.4 + g.border)) + ')');
            setVar(s, 'edge', 'rgba(0,0,0,' + (0.32 * g.border) + ')');
            setVar(s, 'sheen', g.style === 'liquid'
              ? 'linear-gradient(135deg, rgba(255,255,255,0.55), rgba(255,255,255,0.08))'
              : 'linear-gradient(transparent, transparent)');
          } else {
            ['radius','glass','tint','rim','edge','sheen','backdrop','bd-size','bd-pos']
              .forEach(k => { s.removeProperty('--vw-' + k); s.removeProperty('--dy-' + k); });
          }
          this._glassText(!!g);
        },
        _setBackdrop(url, r) {
          const s = document.documentElement && document.documentElement.style; if (!s) return;
          setVar(s, 'backdrop', 'url(' + url + ')');
          setVar(s, 'bd-size', r.sw + 'px ' + r.sh + 'px');
          setVar(s, 'bd-pos', (-r.x) + 'px ' + (-r.y) + 'px');
        },
        _glassText(on) {
          const ID = 'vw-glass-style';
          const old = document.getElementById(ID);
          if (!on) {
            if (old) old.remove();
            if (this._obs) { this._obs.disconnect(); this._obs = null; }
            document.querySelectorAll('.vw-glass-text').forEach(e => e.classList.remove('vw-glass-text'));
            return;
          }
          if (!old) {
            const st = document.createElement('style'); st.id = ID;
            st.textContent = '.vw-glass-text{color:transparent !important;-webkit-text-fill-color:transparent !important;' +
              'background-image:linear-gradient(var(--vw-tint),var(--vw-tint)),var(--vw-sheen),var(--vw-backdrop,linear-gradient(rgba(128,128,128,.5),rgba(128,128,128,.5)));' +
              'background-size:100% 100%,100% 100%,var(--vw-bd-size,100% 100%);' +
              'background-position:0 0,0 0,var(--vw-bd-pos,0 0);' +
              'background-attachment:scroll,scroll,fixed;background-repeat:no-repeat;' +
              '-webkit-background-clip:text;background-clip:text;text-shadow:none !important;' +
              'filter:drop-shadow(-0.8px -0.9px 0 var(--vw-rim)) drop-shadow(0.8px 1px 0 var(--vw-edge));}';
            document.documentElement.appendChild(st);
          }
          const skip = {SCRIPT:1, STYLE:1, TITLE:1, HEAD:1, META:1, CANVAS:1};
          const mark = el => {
            if (!el || el.nodeType !== 1 || skip[el.tagName] || el.classList.contains('vw-glass-text')) return;
            for (const n of el.childNodes) if (n.nodeType === 3 && n.nodeValue.trim()) { el.classList.add('vw-glass-text'); return; }
          };
          const markAll = root => { mark(root); root.querySelectorAll && root.querySelectorAll('*').forEach(mark); };
          markAll(document.body || document.documentElement);
          if (!this._obs) {
            this._obs = new MutationObserver(ms => {
              for (const m of ms) {
                if (m.type === 'characterData') mark(m.target.parentElement);
                else { m.addedNodes.forEach(n => n.nodeType === 1 ? markAll(n) : mark(n.parentElement)); mark(m.target); }
              }
            });
            this._obs.observe(document.documentElement, {childList: true, subtree: true, characterData: true});
          }
        },
        _fontCSS(css) {
          if (!css) return;
          const add = () => { const e = document.createElement('style'); e.textContent = css; document.documentElement.appendChild(e); };
          if (document.documentElement) add(); else document.addEventListener('DOMContentLoaded', add);
        },
        _setOptions(o) { this.options = o; L.opt.forEach(f => f(o)); },
        _update(s) {
          this.system = s.system; this.paused = s.paused;
          const k = JSON.stringify(s.media || null);
          if (k !== lastMedia) {
            lastMedia = k; this._media = s.media || null; this._mediaAt = Date.now();
            const m = this._media;
            const shape = m ? [m.source, m.trackID, m.title, m.artist, m.playing, m.isAd, m.canControl].join('|') : 'null';
            if (shape !== lastShape) { lastShape = shape; fireMedia(); }
          }
          L.sys.forEach(f => f(this.system));
        }
      };
      window.dy = window.vw;   // Dynawall name for the same API; `vw` keeps working for existing mods
      document.addEventListener('DOMContentLoaded', () => window.vw._setGlass(window.vw.glass));
    })();
    """#

    static let blockNet = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#

    static func json(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }
}

struct ModWebView: NSViewRepresentable {
    let mod: InstalledMod
    let instance: ModInstance
    var origin: CGPoint = .zero          // top-left of the mod on the screen
    var screenSize: CGSize = .zero
    var rotation = ModRotation()
    var margin: CGFloat = 0              // extra room around the mod's box, so rotated content isn't clipped
    var stageSize: CGSize = .zero        // the mod's own box (what the page lays itself out in)

    private func rotationDict() -> [String: Any] {
        ["x": rotation.x, "y": rotation.y, "z": rotation.z, "perspective": rotation.perspective, "mode": rotation.mode] as [String: Any]
    }
    private func stageDict() -> [String: Any] {
        ["width": Double(stageSize.width), "height": Double(stageSize.height), "margin": Double(margin)] as [String: Any]
    }
    /// Used only to notice when something changed.
    private func rotationJSON() -> String { ModAPI.json(rotationDict()) + ModAPI.json(stageDict()) }
    /// "rotation, stage" arguments for vw._setRotation(r, s)
    private func rotationArgs() -> String { ModAPI.json(rotationDict()) + ", " + ModAPI.json(stageDict()) }

    private func optionsJSON() -> String {
        var d: [String: Any] = [:]
        for o in mod.manifest.options ?? [] { d[o.id] = (instance.options[o.id] ?? o.defaultValue).any }
        return ModAPI.json(d)
    }

    private func glassJSON() -> String {
        guard let g = instance.glass, g.isOn, let d = try? JSONEncoder().encode(g),
              let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }

    /// Imported fonts this mod can use: the ones it declares plus the ones chosen in its font options.
    private func fontCSS() -> String {
        var fams = mod.manifest.fonts ?? []
        for o in mod.manifest.options ?? [] where o.type == "font" {
            if case .s(let v)? = instance.options[o.id], !v.isEmpty { fams.append(v) }
            else if case .s(let v) = o.defaultValue, !v.isEmpty { fams.append(v) }
        }
        return FontLibrary.shared.webCSS(for: fams)
    }

    private func familiesJSON() -> String { ModAPI.json(FontLibrary.shared.fonts.flatMap { $0.families }) }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let ucc = WKUserContentController()
        let first = optionsJSON()
        let fcss = fontCSS(), gj = glassJSON()
        ucc.addUserScript(WKUserScript(source: ModAPI.js + "\nvw.options = \(first); vw.permissions = \(ModAPI.json(mod.manifest.permissions ?? [])); vw.glass = \(gj); vw.fonts = \(familiesJSON()); vw._fontCSS(\(ModAPI.json([fcss]))[0]); vw.fps = \(Int(SettingsStore.shared.perf.modFPS)); vw._setRotation(\(rotationArgs())); document.addEventListener('DOMContentLoaded', () => vw._setRotation(vw.rotation, vw.stage));",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let conf = WKWebViewConfiguration()
        conf.userContentController = ucc
        context.coordinator.canControl = mod.manifest.permissions?.contains("media.control") == true
        ucc.add(context.coordinator, name: "vw")
        let web = WKWebView(frame: .zero, configuration: conf)
        web.setValue(false, forKey: "drawsBackground")   // transparent
        context.coordinator.attach(web)
        context.coordinator.lastOptions = first
        context.coordinator.lastGlass = gj
        context.coordinator.lastFonts = fcss
        context.coordinator.lastRotation = rotationJSON()
        context.coordinator.lastFPS = SettingsStore.shared.perf.modFPS

        let url = mod.entryURL, dir = mod.dir
        if mod.manifest.permissions?.contains("network") == true {
            web.loadFileURL(url, allowingReadAccessTo: dir)
        } else {
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "vw-block-net", encodedContentRuleList: ModAPI.blockNet) { list, _ in
                if let list = list { ucc.add(list) }
                web.loadFileURL(url, allowingReadAccessTo: dir)
            }
        }
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let now = optionsJSON()
        if now != context.coordinator.lastOptions {
            context.coordinator.lastOptions = now
            web.evaluateJavaScript("window.vw && vw._setOptions(\(now))")
        }
        context.coordinator.glass = instance.glass.flatMap { $0.isOn ? $0 : nil }
        context.coordinator.origin = origin
        context.coordinator.screen = screenSize
        let g = glassJSON()
        if g != context.coordinator.lastGlass {
            context.coordinator.lastGlass = g
            web.evaluateJavaScript("window.vw && vw._setGlass(\(g))")
        }
        let fps = SettingsStore.shared.perf.modFPS
        if fps != context.coordinator.lastFPS {
            context.coordinator.lastFPS = fps
            web.evaluateJavaScript("window.vw && (vw.fps = \(Int(fps)))")
        }
        let rj = rotationJSON()
        if rj != context.coordinator.lastRotation {
            context.coordinator.lastRotation = rj
            web.evaluateJavaScript("window.vw && vw._setRotation(\(rotationArgs()))")
        }
        let fc = fontCSS()
        if fc != context.coordinator.lastFonts {
            context.coordinator.lastFonts = fc
            web.evaluateJavaScript("window.vw && vw._fontCSS(\(ModAPI.json([fc]))[0])")
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        weak var web: WKWebView?
        var canControl = false
        private var sentArt = ""
        private var sentLyrics = ""
        private var pendingLyrics: String?
        var lastFPS = 0.0
        private var pendingArt: String?
        var lastOptions = ""
        var lastGlass = ""
        var lastFonts = ""
        var lastRotation = ""
        var glass: GlassConfig?
        var origin = CGPoint.zero
        var screen = CGSize.zero
        private var feeding = false
        private var feedTimer: Timer?

        deinit { feedTimer?.invalidate() }

        /// Every glassFeedSeconds (Settings > Performance), sends the mod a blurred picture of the wallpaper behind it so glass text can show it.
        private func feed() {
            guard let g = glass, !feeding, screen.width > 0, !SystemMonitor.shared.paused,
                  let web = web, let win = web.window as? WallpaperWindow, let url = win.back.currentURL else { return }
            feeding = true
            let sz = screen, o = origin
            BackdropRenderer.shared.render(url: url, secs: win.back.currentSeconds, screen: sz, blur: g.blur) { [weak self] data in
                self?.feeding = false
                guard let data = data, let web = self?.web else { return }
                let r = ModAPI.json(["sw": Double(sz.width), "sh": Double(sz.height), "x": Double(o.x), "y": Double(o.y)])
                web.evaluateJavaScript("window.vw && vw._setBackdrop(\(ModAPI.json([data]))[0], \(r))")
            }
        }
        private var bag = Set<AnyCancellable>()

        /// Messages from the page. Media commands are only honoured for mods that declare "media.control".
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard canControl, let d = m.body as? [String: Any], d["t"] as? String == "media",
                  let cmd = d["c"] as? String else { return }
            NowPlayingMonitor.shared.send(name: cmd, arg: (d["a"] as? NSNumber)?.doubleValue)
        }

        /// Sends the current cover art to the page when it changed (and the page is ready to take it).
        func pushArtwork() {
            guard let web = web else { return }
            let art = NowPlayingMonitor.shared.artwork
            let key = art?.id ?? ""
            guard key != sentArt, pendingArt != key else { return }
            pendingArt = key
            let arg = art.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
            web.evaluateJavaScript("window.vw ? (vw._artwork(\(arg)), 1) : 0") { [weak self] r, _ in
                self?.pendingArt = nil
                if (r as? NSNumber)?.intValue == 1 { self?.sentArt = key }
            }
        }

        func pushLyrics() {
            guard let web = web else { return }
            let mon = LyricsMonitor.shared
            let l = mon.lyrics
            let off = mon.offset
            let key = (l?.trackID ?? "") + "|" + String(l?.lines.count ?? 0) + "|" + String(off)
            guard key != sentLyrics, pendingLyrics != key else { return }
            pendingLyrics = key
            let arg = l.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
            web.evaluateJavaScript("window.vw ? (vw._lyrics(\(arg), \(off)), 1) : 0") { [weak self] r, _ in
                self?.pendingLyrics = nil
                if (r as? NSNumber)?.intValue == 1 { self?.sentLyrics = key }
            }
        }

        func attach(_ w: WKWebView) {
            web = w
            let secs = max(0.5, SettingsStore.shared.perf.glassFeedSeconds)
            let t = Timer(timeInterval: secs, repeats: true) { [weak self] _ in self?.feed() }
            t.tolerance = secs * 0.25
            RunLoop.main.add(t, forMode: .common)
            feedTimer = t
            let m = SystemMonitor.shared
            Publishers.CombineLatest3(m.$stats, m.$paused, NowPlayingMonitor.shared.$media)
                .sink { [weak self] stats, paused, media in
                    guard let self = self, let web = self.web,
                          let data = try? JSONEncoder().encode(stats),
                          let s = String(data: data, encoding: .utf8) else { return }
                    let mj = media.flatMap { try? JSONEncoder().encode($0) }
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
                    web.evaluateJavaScript("window.vw && vw._update({system:\(s),paused:\(paused),media:\(mj)})")
                    self.pushArtwork()
                    self.pushLyrics()
                }
                .store(in: &bag)
            LyricsMonitor.shared.$lyrics
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushLyrics() }
                .store(in: &bag)
            LyricsMonitor.shared.$offset
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushLyrics() }
                .store(in: &bag)
            NowPlayingMonitor.shared.$artwork
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushArtwork() }
                .store(in: &bag)
            AudioAnalyzer.shared.$json
                .sink { [weak self] j in
                    self?.web?.evaluateJavaScript("window.vw && vw._audio(\(j ?? "null"))")
                }
                .store(in: &bag)
        }
    }
}

struct ModLayerView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var library: ModLibrary
    let layer: ModLayer
    var backdrop: BackdropModel? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(store.mods.filter { $0.enabled && $0.layer == layer }) { inst in
                    if let mod = library.mod(inst.modID) {
                        item(inst, mod, geo.size)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder private func item(_ inst: ModInstance, _ mod: InstalledMod, _ size: CGSize) -> some View {
        let fill = inst.fill == true
        let g = fill ? nil : inst.glass.flatMap { $0.isOn ? $0 : nil }
        let panel = g.flatMap { $0.panel ? $0 : nil }
        let w = fill ? size.width : CGFloat(inst.w)
        let h = fill ? size.height : CGFloat(inst.h)
        let cx = fill ? size.width / 2 : size.width * CGFloat(inst.x)
        let cy = fill ? size.height / 2 : size.height * CGFloat(inst.y)
        let pad = CGFloat(panel?.padding ?? 0)
        let bw = max(1, w - 2 * pad), bh = max(1, h - 2 * pad)          // the page's own box
        let rot = inst.rot ?? mod.manifest.rotation ?? ModRotation()
        // The web view is the "invisible box" that clips. It is made bigger than the page by `m` on every side
        // (same centre), so a rotated page, or a mod that rotates itself, has room to draw.
        let m = fill ? CGFloat(0) : CGFloat(rot.margin(w: Double(bw), h: Double(bh)))
        ZStack {
            if let p = panel { GlassBackground(cfg: p, backdrop: backdrop).frame(width: w, height: h) }
            ModWebView(mod: mod, instance: inst,
                       origin: CGPoint(x: cx - bw / 2 - m, y: cy - bh / 2 - m),
                       screenSize: size,
                       rotation: rot, margin: m, stageSize: CGSize(width: bw, height: bh))
                .frame(width: bw + 2 * m, height: bh + 2 * m)
                .clipShape(RoundedRectangle(cornerRadius: m > 0 ? 0 : CGFloat(panel?.corner ?? 0), style: .continuous))
        }
        .frame(width: w, height: h)
        .opacity(inst.opacity)
        .position(x: cx, y: cy)
    }
}
