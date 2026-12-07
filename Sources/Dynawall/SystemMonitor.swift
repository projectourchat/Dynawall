// Dynawall · by Neoblizz7x
import Foundation
import IOKit.ps
import Combine

struct SystemStats: Codable, Equatable {
    var cpu: Double = 0
    var memory: Double = 0
    var battery: Double? = nil
    var charging: Bool = false
    var trashItems: Int? = nil
    var trashBytes: Int64? = nil
}

final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()
    @Published var stats = SystemStats()
    @Published var paused = false
    /// The last ~5 minutes of cpu / memory / battery, one value per second, oldest first. Kept here (not in each mod)
    /// so a graph is already full the moment a mod starts. Read on the main thread.
    private(set) var history: [String: [Double]] = [:]
    static let historyLimit = 300
    private var prev: (busy: UInt64, total: UInt64)?
    private var trashItems: Int?
    private var trashBytes: Int64?

    private init() {
        refreshTrash()
        tick()
        let t1 = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, !self.paused else { return }      // nothing is shown while paused
            self.tick()
        }
        t1.tolerance = 0.3
        let t2 = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self = self, !self.paused else { return }
            self.refreshTrash()
        }
        t2.tolerance = 10
    }

    /// Counts items in ~/.Trash. Needs Full Disk Access; without it the values stay nil.
    private func refreshTrash() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fm = FileManager.default
            let url = URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")
            var items: Int? = nil
            var bytes: Int64? = nil
            if let kids = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                items = kids.count
                var total: Int64 = 0
                if let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileAllocatedSizeKey], options: [.skipsHiddenFiles]) {
                    for case let u as URL in en {
                        total += Int64((try? u.resourceValues(forKeys: [.fileAllocatedSizeKey]))?.fileAllocatedSize ?? 0)
                    }
                }
                bytes = total
            }
            DispatchQueue.main.async { self?.trashItems = items; self?.trashBytes = bytes }
        }
    }

    private func record(_ key: String, _ value: Double) {
        var a = history[key] ?? []
        a.append(value.isFinite ? value : 0)
        if a.count > SystemMonitor.historyLimit { a.removeFirst(a.count - SystemMonitor.historyLimit) }
        history[key] = a
    }

    private func tick() {
        var s = SystemStats()
        s.cpu = cpu()
        s.memory = memory()
        if let b = battery() { s.battery = b.0; s.charging = b.1 }
        s.trashItems = trashItems
        s.trashBytes = trashBytes
        record("cpu", s.cpu)
        record("memory", s.memory)
        if let b = s.battery { record("battery", b) }
        stats = s
    }

    private func cpu() -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info()
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let t = info.cpu_ticks   // user, system, idle, nice
        let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3)
        let total = busy + UInt64(t.2)
        defer { prev = (busy, total) }
        guard let p = prev, total > p.total else { return 0 }
        return Double(busy - p.busy) / Double(total - p.total) * 100
    }

    private func memory() -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var s = vm_statistics64()
        let r = withUnsafeMutablePointer(to: &s) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let pages = UInt64(s.active_count) + UInt64(s.wire_count) + UInt64(s.compressor_page_count)
        return Double(pages) * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory) * 100
    }

    private func battery() -> (Double, Bool)? {
        guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snap)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(snap, ps)?.takeUnretainedValue() as? [String: Any],
               let cur = d[kIOPSCurrentCapacityKey] as? Int,
               let mx = d[kIOPSMaxCapacityKey] as? Int, mx > 0 {
                return (Double(cur) / Double(mx) * 100, (d[kIOPSIsChargingKey] as? Bool) ?? false)
            }
        }
        return nil
    }
}
