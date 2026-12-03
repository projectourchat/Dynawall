import SwiftUI
import WebKit
import Combine

enum ModAPI {
    /// Injected into every mod before its own scripts run.
    static let js = #"""
    (function(){
      const L = {opt: [], sys: []};
      window.vw = {
        options: {},
        system: {cpu: 0, memory: 0, battery: null, charging: false},
        paused: false,
        get time() { return new Date(); },
        onOptionChanged(f) { L.opt.push(f); },
        onUpdate(f) { L.sys.push(f); },
        _setOptions(o) { this.options = o; L.opt.forEach(f => f(o)); },
        _update(s) { this.system = s.system; this.paused = s.paused; L.sys.forEach(f => f(this.system)); }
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
            Publishers.CombineLatest(m.$stats, m.$paused)
                .sink { [weak self] stats, paused in
                    guard let self = self, let web = self.web,
                          let data = try? JSONEncoder().encode(stats),
                          let s = String(data: data, encoding: .utf8) else { return }
                    web.evaluateJavaScript("window.vw && vw._update({system:\(s),paused:\(paused)})")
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
                            .frame(width: CGFloat(inst.w), height: CGFloat(inst.h))
                            .opacity(inst.opacity)
                            .position(x: geo.size.width * CGFloat(inst.x),
                                      y: geo.size.height * CGFloat(inst.y))
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
