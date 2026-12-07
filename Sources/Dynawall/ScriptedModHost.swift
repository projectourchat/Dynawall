// Dynawall · by Neoblizz7x
// Runs one scene mod instance: a JavaScriptCore context (no DOM, no file access, no network unless the
// manifest asks for it) that is fed Dynawall's live data and hands back a scene tree to draw.
//
// Efficiency rules this file follows:
//  - all JavaScript runs on its own serial queue, so a slow or stuck mod can never freeze the wallpaper or Settings
//  - data is pushed only when it changes ("static" payload); a tiny tick payload is sent only as often as the mod asks
//  - the scene is only republished to SwiftUI when its JSON actually changed
//  - ticks stop while the wallpaper is paused / covered

import Foundation
import JavaScriptCore
import Combine
import AppKit

// MARK: - Per-mod saved data (dy.storage)

enum ModDataStore {
    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Dynawall/ModData", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func file(_ modID: String) -> URL {
        let safe = modID.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
        return dir.appendingPathComponent(safe + ".json")
    }

    static func read(_ modID: String) -> [String: Any] {
        guard let d = try? Data(contentsOf: file(modID)),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }

    static func write(_ modID: String, json: String) {
        try? json.data(using: .utf8)?.write(to: file(modID), options: .atomic)
    }
}

// MARK: - Message bus between mods (permission "bus")

final class ModBus {
    static let shared = ModBus()
    private let lock = NSLock()
    private let hosts = NSHashTable<ScriptedModHost>.weakObjects()

    func add(_ h: ScriptedModHost) {
        lock.lock(); hosts.add(h); lock.unlock()
    }

    func publish(from: ScriptedModHost, topic: String, json: String) {
        lock.lock(); let all = hosts.allObjects; lock.unlock()
        for h in all where h !== from && h.canUseBus {
            h.deliverBus(topic: topic, json: json, from: from.modID)
        }
    }
}

// MARK: - Host

final class ScriptedModHost: ObservableObject {
    @Published private(set) var root: SceneNode? = nil
    @Published private(set) var failure: String? = nil

    let mod: InstalledMod
    let instanceID: UUID
    var modID: String { mod.id }
    let perms: Set<String>
    var canUseBus: Bool { perms.contains("bus") }

    private let queue: DispatchQueue
    private let usesAudio: Bool
    private let usesApps: Bool

    // queue-confined
    private var js: JSContext?
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var storageWork: DispatchWorkItem?

    // main-thread
    private var ready = false
    private var busy = false
    private var again = false
    private var stopped = false
    private var lastTree = ""
    private var tickTimer: Timer?
    private var bag = Set<AnyCancellable>()
    private var options: [String: Any] = [:]
    private var pending: [String: Any] = [:]

    init(mod: InstalledMod, instanceID: UUID) {
        let p = Set(mod.manifest.permissions ?? [])
        self.mod = mod
        self.instanceID = instanceID
        self.perms = p
        self.usesAudio = p.contains("audio")
        self.usesApps = p.contains("apps")
        self.queue = DispatchQueue(label: "dynawall.mod." + mod.id, qos: .userInitiated)
        ModBus.shared.add(self)
        if usesAudio { AudioSpectrumProvider.shared.retain() }
        if usesApps { AppMonitor.shared.retain() }
        observe()
        load()
    }

    deinit {
        stopped = true
        tickTimer?.invalidate()
        for t in timers.values { t.cancel() }
        timers.removeAll()
        js = nil
        if usesAudio { AudioSpectrumProvider.shared.release() }
        if usesApps { AppMonitor.shared.release() }
    }

    // MARK: configuration from the view (main)

    func configure(size: CGSize, options: [String: Any]) {
        self.options = options
        pending["size"] = ["width": Double(size.width), "height": Double(size.height)]
        pending["options"] = mergedOptions()
        if tickTimer == nil { configureTicks() }
        requestCycle()
    }

    private func mergedOptions() -> [String: Any] {
        var o: [String: Any] = [:]
        for opt in mod.manifest.options ?? [] { o[opt.id] = opt.defaultValue.any }
        for (k, v) in options { o[k] = v }
        return o
    }

    // MARK: live data (main)

    private func observe() {
        let np = NowPlayingMonitor.shared
        np.$media.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.mediaChanged() }.store(in: &bag)
        np.$artwork.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.mediaChanged() }.store(in: &bag)

        let ly = LyricsMonitor.shared
        ly.$lyrics.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.lyricsChanged() }.store(in: &bag)
        ly.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.lyricsChanged() }.store(in: &bag)
        ly.$offset.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.lyricsChanged() }.store(in: &bag)
        ly.$enabled.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.lyricsChanged() }.store(in: &bag)

        let sys = SystemMonitor.shared
        sys.$paused.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.pausedChanged() }.store(in: &bag)
        if usesApps {
            AppMonitor.shared.changed.receive(on: DispatchQueue.main)
                .sink { [weak self] in self?.appsChanged() }.store(in: &bag)
            appsChanged()
        }
        if perms.contains("systemMetrics") {
            sys.$stats.removeDuplicates().receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.systemChanged() }.store(in: &bag)
        }
    }

    private func fin(_ d: Double) -> Double { d.isFinite ? d : 0 }

    private func mediaPayload() -> Any {
        let np = NowPlayingMonitor.shared
        guard let m = np.media else { return NSNull() }
        var d: [String: Any] = [
            "source": m.source, "app": m.app, "kind": m.kind,
            "title": m.title, "artist": m.artist, "album": m.album,
            "playing": m.playing, "isAd": m.isAd,
            "position": fin(m.position), "duration": fin(m.duration),
            "stamp": (np.positionStamp.timeIntervalSince1970 * 1000).rounded(),
            "rate": fin(m.rate), "live": m.live, "estimated": m.estimated,
            "trackID": m.trackID, "url": m.url,
            "canControl": m.canControl, "canSeek": m.canSeek
        ]
        if let a = np.artwork, a.id == m.trackID {
            d["artwork"] = "@artwork:" + a.id
            d["color"] = a.color
        }
        return d
    }

    private func lyricsPayload() -> Any {
        let lm = LyricsMonitor.shared
        guard lm.enabled, let L = lm.lyrics, L.trackID == NowPlayingMonitor.shared.media?.trackID else { return NSNull() }
        let lines = L.lines.map { l -> [String: Any] in ["t": fin(l.t), "text": l.text] }
        let d: [String: Any] = [
            "trackID": L.trackID, "synced": L.synced, "instrumental": L.instrumental,
            "lines": lines, "plain": L.plain, "source": L.source,
            "duration": fin(L.duration), "offset": fin(lm.offset)
        ]
        return d
    }

    private func mediaChanged() {
        pending["media"] = mediaPayload()
        pending["lyrics"] = lyricsPayload()       // lyrics only count for the current track
        requestCycle()
    }

    private func lyricsChanged() {
        let lm = LyricsMonitor.shared
        pending["lyrics"] = lyricsPayload()
        pending["lyricsState"] = lm.enabled ? lm.state : "off"
        requestCycle()
    }

    private func systemChanged() {
        let s = SystemMonitor.shared.stats
        var d: [String: Any] = ["cpu": fin(s.cpu), "memory": fin(s.memory), "charging": s.charging]
        if let b = s.battery { d["battery"] = fin(b) }
        if let t = s.trashItems { d["trashItems"] = t }
        if let t = s.trashBytes { d["trashBytes"] = t }
        var hist: [String: Any] = [:]
        for (k, v) in SystemMonitor.shared.history { hist[k] = v.suffix(120).map { fin($0) } }
        d["history"] = hist
        pending["system"] = d
        requestCycle()
    }

    private func appsChanged() {
        pending["apps"] = AppMonitor.shared.payload
        requestCycle()
    }

    private func pausedChanged() {
        let p = SystemMonitor.shared.paused
        pending["paused"] = p
        if p { tickTimer?.invalidate(); tickTimer = nil } else if ready { configureTicks() }
        requestCycle()
    }

    // MARK: ticks and cycles (main)

    private func configureTicks() {
        tickTimer?.invalidate()
        tickTimer = nil
        guard !stopped, !SystemMonitor.shared.paused else { return }
        let want = mod.manifest.tick ?? 1
        guard want > 0 else { return }
        let hz = min(want, max(1, SettingsStore.shared.perf.modFPS))
        let t = Timer(timeInterval: 1 / hz, repeats: true) { [weak self] _ in self?.requestCycle(fromTimer: true) }
        t.tolerance = (1 / hz) * 0.15
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
    }

    private func takeStatic() -> String? {
        guard !pending.isEmpty else { return nil }
        var clean: [String: Any] = [:]
        for (k, v) in pending where JSONSerialization.isValidJSONObject([k: v]) { clean[k] = v }
        pending = [:]
        guard !clean.isEmpty, let d = try? JSONSerialization.data(withJSONObject: clean) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private func num(_ v: Float) -> String { v.isFinite ? String(format: "%.3f", Double(v)) : "0" }

    private func tickJSON() -> String {
        var s = "{\"now\":\(Int64(Date().timeIntervalSince1970 * 1000))"
        if usesAudio {
            let lv = AudioSpectrumProvider.shared.levels
            func avg(_ a: Int, _ b: Int) -> Float {
                let hi = min(b, lv.count)
                guard a < hi else { return 0 }
                return lv[a..<hi].reduce(0, +) / Float(hi - a)
            }
            s += ",\"audio\":{\"level\":\(num(AudioAnalyzer.shared.level)),\"bass\":\(num(avg(0, 6))),"
            s += "\"mid\":\(num(avg(6, 24))),\"treble\":\(num(avg(24, 64))),\"bands\":["
            s += lv.map { num($0) }.joined(separator: ",") + "]}"
        }
        return s + "}"
    }

    private func requestCycle(fromTimer: Bool = false) {
        guard ready, !stopped else { return }
        if busy {
            if !fromTimer { again = true }
            return
        }
        busy = true
        let s = takeStatic()
        let t = tickJSON()
        queue.async { [weak self] in
            guard let self = self else { return }
            let out = self.runStep(s, t)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.busy = false
                self.publish(out)
                if self.again {
                    self.again = false
                    self.requestCycle()
                }
            }
        }
    }

    private func publish(_ out: String?) {
        guard let s = out, s != lastTree else { return }
        lastTree = s
        root = (s == "null") ? nil : SceneNode.parse(s)
    }

    // MARK: JavaScript (queue)

    private func arg(_ s: String?) -> Any {
        if let s = s { return s }
        return NSNull()
    }

    private func runStep(_ s: String?, _ t: String?) -> String? {
        guard let ctx = js, let f = ctx.objectForKeyedSubscript("__dyStep"), f.isObject else { return nil }
        guard let r = f.call(withArguments: [arg(s), arg(t)]), r.isString else { return nil }
        return r.toString()
    }

    /// Calls a JS entry point (timer, http, bus) and then renders once, so state changes show up at once.
    private func callJS(_ name: String, _ args: [Any]) {
        guard let ctx = js, let f = ctx.objectForKeyedSubscript(name), f.isObject else { return }
        _ = f.call(withArguments: args)
        let out = runStep(nil, nil)
        DispatchQueue.main.async { [weak self] in self?.publish(out) }
    }

    func deliverBus(topic: String, json: String, from: String) {
        queue.async { [weak self] in self?.callJS("__dyBus", [topic, json, from]) }
    }

    private func fail(_ message: String) {
        ModConsole.shared.log(modID, "error", message)
        DispatchQueue.main.async { [weak self] in self?.failure = message }
    }

    private func safeFile(_ name: String) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("..") else { return nil }
        let base = mod.dir.resolvingSymlinksInPath()
        let u = base.appendingPathComponent(name).standardizedFileURL
        guard u.path.hasPrefix(base.standardizedFileURL.path) else { return nil }
        return u
    }

    private func readText(_ name: String, limit: Int) -> String? {
        guard let u = safeFile(name), let d = try? Data(contentsOf: u), d.count <= limit else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private func load() {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard let ctx = JSContext() else { self.fail("Could not start the script engine"); return }
            self.js = ctx
            ctx.exceptionHandler = { [weak self] _, exc in
                guard let self = self, let exc = exc else { return }
                var msg = exc.toString() ?? "script error"
                if let line = exc.objectForKeyedSubscript("line"), line.isNumber { msg += " (line \(line.toInt32()))" }
                ModConsole.shared.log(self.modID, "error", msg)
            }
            self.installBridges(ctx)
            _ = ctx.evaluateScript(ModEmbedded.prelude, withSourceURL: URL(string: "dynawall://runtime.js"))

            let initInfo: [String: Any] = [
                "modID": self.modID,
                "permissions": Array(self.perms).sorted(),
                "storage": ModDataStore.read(self.modID)
            ]
            if let d = try? JSONSerialization.data(withJSONObject: initInfo), let s = String(data: d, encoding: .utf8) {
                _ = ctx.objectForKeyedSubscript("__dyInit")?.call(withArguments: [s])
            }

            let sceneName = self.mod.manifest.scene ?? "scene.json"
            let scriptName = self.mod.manifest.script ?? "main.js"
            var found = false
            if let scene = self.readText(sceneName, limit: 512_000) {
                found = true
                _ = ctx.objectForKeyedSubscript("__dyLoadScene")?.call(withArguments: [scene])
            }
            if let script = self.readText(scriptName, limit: 1_000_000), let url = self.safeFile(scriptName) {
                found = true
                _ = ctx.evaluateScript(script, withSourceURL: url)
            }
            if !found {
                self.fail("This mod has no \(sceneName) or \(scriptName)")
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.stopped else { return }
                self.ready = true
                if self.tickTimer == nil { self.configureTicks() }
                self.requestCycle()
            }
        }
    }

    // MARK: native functions the JS runtime calls (permission checks live here, not only in JS)

    private func installBridges(_ ctx: JSContext) {
        guard let native = JSValue(newObjectIn: ctx) else { return }
        func put(_ name: String, _ block: AnyObject) { native.setObject(block, forKeyedSubscript: name as NSString) }

        let log: @convention(block) (String?, String?) -> Void = { [weak self] level, msg in
            guard let self = self else { return }
            ModConsole.shared.log(self.modID, level ?? "info", msg ?? "")
        }
        put("log", unsafeBitCast(log, to: AnyObject.self))

        let requestRender: @convention(block) () -> Void = { [weak self] in
            self?.queue.async { [weak self] in self?.callJS("__dyNoop", []) }
        }
        put("requestRender", unsafeBitCast(requestRender, to: AnyObject.self))

        let setTimer: @convention(block) (Double, Double, Double) -> Void = { [weak self] id, ms, repeats in
            guard let self = self, id.isFinite else { return }
            let key = Int(id)
            self.timers[key]?.cancel()
            let interval = max(0.05, ms / 1000)
            let isRepeat = repeats != 0
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            if isRepeat {
                t.schedule(deadline: .now() + interval, repeating: interval)
            } else {
                t.schedule(deadline: .now() + interval)
            }
            t.setEventHandler { [weak self] in
                guard let self = self else { return }
                if !isRepeat { self.timers[key]?.cancel(); self.timers[key] = nil }
                self.callJS("__dyTimer", [key])
            }
            self.timers[key] = t
            t.resume()
        }
        put("setTimer", unsafeBitCast(setTimer, to: AnyObject.self))

        let clearTimer: @convention(block) (Double) -> Void = { [weak self] id in
            guard let self = self, id.isFinite else { return }
            self.timers[Int(id)]?.cancel()
            self.timers[Int(id)] = nil
        }
        put("clearTimer", unsafeBitCast(clearTimer, to: AnyObject.self))

        let storageSave: @convention(block) (String?) -> Void = { [weak self] json in
            guard let self = self, let json = json, json.utf8.count <= 262_144 else { return }
            self.storageWork?.cancel()
            let id = self.modID
            let w = DispatchWorkItem { ModDataStore.write(id, json: json) }
            self.storageWork = w
            self.queue.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
        put("storageSave", unsafeBitCast(storageSave, to: AnyObject.self))

        let player: @convention(block) (String?, Double) -> Double = { [weak self] name, arg in
            guard let self = self, self.perms.contains("media.control"), let name = name else { return 0 }
            let a: Double? = arg.isNaN ? nil : arg
            DispatchQueue.main.async { NowPlayingMonitor.shared.send(name: name, arg: a) }
            return 1
        }
        put("player", unsafeBitCast(player, to: AnyObject.self))

        let appControl: @convention(block) (String?, String?) -> Double = { [weak self] cmd, id in
            guard let self = self, self.perms.contains("apps.control"), let cmd = cmd, let id = id, !id.isEmpty,
                  id.count < 200 else { return 0 }
            DispatchQueue.main.async { AppMonitor.shared.perform(cmd, bundleID: id) }
            return 1
        }
        put("appControl", unsafeBitCast(appControl, to: AnyObject.self))

        let busPublish: @convention(block) (String?, String?) -> Void = { [weak self] topic, json in
            guard let self = self, self.perms.contains("bus"), let topic = topic, let json = json,
                  json.utf8.count <= 65_536 else { return }
            ModBus.shared.publish(from: self, topic: topic, json: json)
        }
        put("busPublish", unsafeBitCast(busPublish, to: AnyObject.self))

        let http: @convention(block) (Double, String?, String?, String?, String?) -> Void = { [weak self] id, url, method, headers, body in
            guard let self = self else { return }
            let rid = id
            func finish(_ status: Int, _ text: String) {
                self.queue.async { self.callJS("__dyHttp", [rid, status, text]) }
            }
            guard self.perms.contains("network") else { finish(0, "The 'network' permission is missing in manifest.json"); return }
            guard let url = url, let u = URL(string: url), let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { finish(0, "Only http(s) URLs are allowed"); return }
            var req = URLRequest(url: u, timeoutInterval: 20)
            req.httpMethod = (method ?? "GET").uppercased()
            if let h = headers, let d = h.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
                for (k, v) in obj { req.setValue(v, forHTTPHeaderField: k) }
            }
            if let b = body, !b.isEmpty { req.httpBody = b.data(using: .utf8) }
            URLSession.shared.dataTask(with: req) { data, resp, err in
                if let err = err { finish(0, err.localizedDescription); return }
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 200
                let text = String(data: (data ?? Data()).prefix(2_000_000), encoding: .utf8) ?? ""
                finish(status, text)
            }.resume()
        }
        put("http", unsafeBitCast(http, to: AnyObject.self))

        let lyricsProvide: @convention(block) (String?) -> Void = { [weak self] json in
            guard let self = self, self.perms.contains("lyrics.write"), let json = json,
                  let d = json.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            DispatchQueue.main.async {
                guard let tid = NowPlayingMonitor.shared.media?.trackID, !tid.isEmpty else { return }
                let raw = (o["lines"] as? [[String: Any]]) ?? []
                let lines = raw.compactMap { l -> LyricLine? in
                    guard let t = l["t"] as? Double, t.isFinite, let text = l["text"] as? String else { return nil }
                    return LyricLine(t: t, text: text)
                }
                let synced = ((o["synced"] as? Bool) ?? false) && !lines.isEmpty
                let info = LyricsInfo(
                    trackID: tid, synced: synced, instrumental: (o["instrumental"] as? Bool) ?? false,
                    lines: lines, plain: (o["plain"] as? String) ?? lines.map { $0.text }.joined(separator: "\n"),
                    source: (o["source"] as? String) ?? "mod", duration: (o["duration"] as? Double) ?? 0)
                LyricsMonitor.shared.provide(info)
            }
        }
        put("lyricsProvide", unsafeBitCast(lyricsProvide, to: AnyObject.self))

        let lyricsOffset: @convention(block) (Double) -> Void = { [weak self] v in
            guard let self = self, self.perms.contains("lyrics.write"), v.isFinite else { return }
            DispatchQueue.main.async { LyricsMonitor.shared.offset = v }
        }
        put("lyricsOffset", unsafeBitCast(lyricsOffset, to: AnyObject.self))

        let lyricsClear: @convention(block) () -> Void = { [weak self] in
            guard let self = self, self.perms.contains("lyrics.write") else { return }
            DispatchQueue.main.async {
                if let tid = NowPlayingMonitor.shared.media?.trackID { LyricsMonitor.shared.clearOverride(trackID: tid) }
            }
        }
        put("lyricsClear", unsafeBitCast(lyricsClear, to: AnyObject.self))

        let lyricsRetry: @convention(block) () -> Void = { [weak self] in
            guard let self = self, self.perms.contains("lyrics.write") else { return }
            DispatchQueue.main.async { LyricsMonitor.shared.retry() }
        }
        put("lyricsRetry", unsafeBitCast(lyricsRetry, to: AnyObject.self))

        ctx.setObject(native, forKeyedSubscript: "__native" as NSString)
    }
}
