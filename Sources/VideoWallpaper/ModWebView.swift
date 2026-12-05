import SwiftUI
import WebKit
import Combine

enum ModAPI {
    /// Injected into every mod before its own scripts run.
    static let js = #"""
    (function(){
      const L = {opt: [], sys: [], aud: []};
      let lastMedia = 'null';
      window.vw = {
        options: {},
        system: {cpu: 0, memory: 0, battery: null, charging: false},
        paused: false,
        audio: null,
        _media: null, _mediaAt: 0,
        get time() { return new Date(); },
        get media() {
          const m = this._media;
          if (!m) return null;
          let p = m.position;
          if (m.playing) p = Math.min(m.duration || p, p + (Date.now() - this._mediaAt) / 1000);
          return {source: m.source, title: m.title, artist: m.artist, playing: m.playing, duration: m.duration, position: p};
        },
        onOptionChanged(f) { L.opt.push(f); },
        onUpdate(f) { L.sys.push(f); },
        onAudio(f) { L.aud.push(f); },
        _audio(a) {
          this.audio = a ? {bands: a.b, wave: a.w, level: a.l, bass: a.ba, mid: a.m, treble: a.t} : null;
          L.aud.forEach(f => f(this.audio));
        },
        glass: null, fonts: [],
        _setGlass(g) {
          this.glass = g;
          const r = document.documentElement; if (!r) return;
          if (g) { r.style.setProperty('--vw-radius', g.corner + 'px'); r.style.setProperty('--vw-glass', g.style); }
          else { r.style.removeProperty('--vw-radius'); r.style.removeProperty('--vw-glass'); }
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
          if (k !== lastMedia) { lastMedia = k; this._media = s.media || null; this._mediaAt = Date.now(); }
          L.sys.forEach(f => f(this.system));
        }
      };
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
        ucc.addUserScript(WKUserScript(source: ModAPI.js + "\nvw.options = \(first); vw.glass = \(gj); vw.fonts = \(familiesJSON()); vw._fontCSS(\(ModAPI.json([fcss]))[0]);",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let conf = WKWebViewConfiguration()
        conf.userContentController = ucc
        let web = WKWebView(frame: .zero, configuration: conf)
        web.setValue(false, forKey: "drawsBackground")   // transparent
        context.coordinator.attach(web)
        context.coordinator.lastOptions = first
        context.coordinator.lastGlass = gj
        context.coordinator.lastFonts = fcss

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
        let g = glassJSON()
        if g != context.coordinator.lastGlass {
            context.coordinator.lastGlass = g
            web.evaluateJavaScript("window.vw && vw._setGlass(\(g))")
        }
        let fc = fontCSS()
        if fc != context.coordinator.lastFonts {
            context.coordinator.lastFonts = fc
            web.evaluateJavaScript("window.vw && vw._fontCSS(\(ModAPI.json([fc]))[0])")
        }
    }

    final class Coordinator {
        weak var web: WKWebView?
        var lastOptions = ""
        var lastGlass = ""
        var lastFonts = ""
        private var bag = Set<AnyCancellable>()

        func attach(_ w: WKWebView) {
            web = w
            let m = SystemMonitor.shared
            Publishers.CombineLatest3(m.$stats, m.$paused, NowPlayingMonitor.shared.$media)
                .sink { [weak self] stats, paused, media in
                    guard let self = self, let web = self.web,
                          let data = try? JSONEncoder().encode(stats),
                          let s = String(data: data, encoding: .utf8) else { return }
                    let mj = media.flatMap { try? JSONEncoder().encode($0) }
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
                    web.evaluateJavaScript("window.vw && vw._update({system:\(s),paused:\(paused),media:\(mj)})")
                }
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

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(store.mods.filter { $0.enabled && $0.layer == layer }) { inst in
                    if let mod = library.mod(inst.modID) {
                        let g = inst.fill == true ? nil : inst.glass.flatMap { $0.isOn ? $0 : nil }
                        ZStack {
                            if let g = g { GlassBackground(cfg: g) }
                            ModWebView(mod: mod, instance: inst)
                                .padding(g.map { CGFloat($0.padding) } ?? 0)
                                .clipShape(RoundedRectangle(cornerRadius: g.map { CGFloat($0.corner) } ?? 0, style: .continuous))
                        }
                            .frame(width: inst.fill == true ? geo.size.width : CGFloat(inst.w),
                                   height: inst.fill == true ? geo.size.height : CGFloat(inst.h))
                            .opacity(inst.opacity)
                            .position(x: inst.fill == true ? geo.size.width / 2 : geo.size.width * CGFloat(inst.x),
                                      y: inst.fill == true ? geo.size.height / 2 : geo.size.height * CGFloat(inst.y))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
