// Dynawall · by Neoblizz7x
import Foundation
import CoreAudio

/// Which apps are making sound right now, read from CoreAudio's process list (macOS 14.2+, no permission needed).
///
/// This is what lets Dynawall tell "playing" from "paused" on a YouTube tab even when the browser does not allow
/// scripting. On older macOS the list is unavailable and `outputtingBundleIDs()` returns `nil`.
enum AudioActivity {
    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }

    private static func address(_ selector: String) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: code(selector),
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: 0)            // 0 = main element
    }

    /// Lower-cased bundle identifiers of every process that is currently outputting audio, or nil if unsupported.
    static func outputtingBundleIDs() -> Set<String>? {
        var listAddr = address("prs#")                     // kAudioHardwarePropertyProcessObjectList
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &listAddr, 0, nil, &size) == noErr else { return nil }
        if size == 0 { return Set<String>() }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &listAddr, 0, nil, &size, &ids) == noErr else { return nil }

        var out = Set<String>()
        for obj in ids {
            var runAddr = address("piro")                  // kAudioProcessPropertyIsRunningOutput
            var flag: UInt32 = 0
            var flagSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(obj, &runAddr, 0, nil, &flagSize, &flag) == noErr, flag != 0 else { continue }

            var idAddr = address("pbid")                   // kAudioProcessPropertyBundleID
            var cf: Unmanaged<CFString>? = nil
            var cfSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let st = withUnsafeMutablePointer(to: &cf) {
                AudioObjectGetPropertyData(obj, &idAddr, 0, nil, &cfSize, $0)
            }
            if st == noErr, let unmanaged = cf {
                let s = unmanaged.takeRetainedValue() as String
                if !s.isEmpty { out.insert(s.lowercased()) }
            }
        }
        return out
    }

    /// True/false whether any of `prefixes` (lower-case bundle id prefixes) is making sound; nil when unknown.
    static func isOutputting(prefixes: [String]) -> Bool? {
        guard let ids = outputtingBundleIDs() else { return nil }
        return ids.contains { id in prefixes.contains { id.hasPrefix($0) } }
    }
}
