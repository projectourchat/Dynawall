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
        _setOptions(o) { this.options = o; L.opt.forEach(f => f(o)); },
        _update(s) {
          this.system = s.system; this.paused = s.paused;
          const k = JSON.stringify(s.media || null);
          if (k !== lastMedia) { lastMedia = k; this._media = s.media || null; this._mediaAt = Date.now(); }
          L.sys.forEach(f => f(this.system));
        }
      };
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

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let ucc = WKUserContentController()
        let first = optionsJSON()
        ucc.addUserScript(WKUserScript(source: ModAPI.js + "\nvw.options = \(first);",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let conf = WKWebViewConfiguration()
        conf.userContentController = ucc
        let web = WKWebView(frame: .zero, configuration: conf)
        web.setValue(false, forKey: "drawsBackground")   // transparent
        context.coordinator.attach(web)
        context.coordinator.lastOptions = first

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
    }

    final class Coordinator {
        weak var web: WKWebView?
        var lastOptions = ""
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
                        ModWebView(mod: mod, instance: inst)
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
