// Dynawall · by Neoblizz7x
import Foundation
import AVFoundation
import AudioToolbox
import CoreMedia
import ScreenCaptureKit

struct CaptureError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Captures system audio, or one app's audio, with ScreenCaptureKit (macOS 13+, needs Screen Recording permission).
@available(macOS 13.0, *)
final class SCAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "dynawall.sck.audio")
    var onSamples: (([Float], Double) -> Void)?
    var onStop: ((Error?) -> Void)?

    func start(bundleID: String?) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw CaptureError(message: "No display found") }

        let filter: SCContentFilter
        if let id = bundleID {
            guard let app = content.applications.first(where: { $0.bundleIdentifier == id }) else {
                throw CaptureError(message: "That app is not running")
            }
            filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        }

        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 44100
        cfg.channelCount = 2
        cfg.width = 2
        cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() {
        let s = stream
        stream = nil
        s?.stopCapture { _ in }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { onStop?(error) }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid,
              let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee else { return }

        var size = 0
        _ = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &size, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard size > 0 else { return }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let ablPtr = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        let st = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: ablPtr, bufferListSize: size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment), blockBufferOut: &block)
        guard st == noErr else { return }

        let list = UnsafeMutableAudioBufferListPointer(ablPtr)
        var chanTotal = 0
        for b in list { chanTotal += max(1, Int(b.mNumberChannels)) }
        var mono = [Float]()
        for b in list {
            guard let d = b.mData else { continue }
            let ch = max(1, Int(b.mNumberChannels))
            let frames = Int(b.mDataByteSize) / MemoryLayout<Float>.size / ch
            let p = d.assumingMemoryBound(to: Float.self)
            if mono.isEmpty { mono = [Float](repeating: 0, count: frames) }
            let m = min(frames, mono.count)
            for i in 0..<m {
                var s: Float = 0
                for c in 0..<ch { s += p[i * ch + c] }
                mono[i] += s / Float(chanTotal)
            }
        }
        if !mono.isEmpty { onSamples?(mono, asbd.mSampleRate) }
    }
}

/// Listens to the default input device (microphone, or a virtual device such as BlackHole / Loopback).
final class InputCapture {
    private let engine = AVAudioEngine()
    var onSamples: (([Float], Double) -> Void)?

    func start() throws {
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw CaptureError(message: "No input device available") }
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let data = buf.floatChannelData else { return }
            let n = Int(buf.frameLength), c = Int(buf.format.channelCount)
            var mono = [Float](repeating: 0, count: n)
            for i in 0..<n {
                var s: Float = 0
                for k in 0..<c { s += data[k][i] }
                mono[i] = s / Float(c)
            }
            self?.onSamples?(mono, buf.format.sampleRate)
        }
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
