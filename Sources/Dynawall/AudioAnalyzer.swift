// Dynawall · by Neoblizz7x
import Foundation
import Accelerate
import Combine

/// Turns raw mono samples into 64 log-spaced spectrum bands + level/bass/mid/treble, ~30 times per second.
final class AudioAnalyzer: ObservableObject {
    static let shared = AudioAnalyzer()
    @Published var json: String? = nil     // legacy JSON for any remaining consumers
    @Published var level: Float = 0
    @Published var bands: [Float] = Array(repeating: 0, count: 64)

    private let n = 2048
    private let bandCount = 64
    private let setup: FFTSetup
    private var window: [Float]
    private var ring = [Float]()
    private var sampleRate: Double = 44100
    private let lock = NSLock()
    private var smoothed = [Float](repeating: 0, count: 64)
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "dynawall.audio.fft", qos: .userInitiated)

    private init() {
        setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: 2048)
        vDSP_hann_window(&window, vDSP_Length(2048), Int32(vDSP_HANN_NORM))
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)       // the FFT runs off the main thread
        t.schedule(deadline: .now(), repeating: 1.0 / 30.0, leeway: .milliseconds(4))
        t.setEventHandler { [weak self] in self?.compute() }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        lock.lock(); ring.removeAll(); lock.unlock()
        queue.async { [weak self] in
            guard let self = self else { return }
            self.smoothed = [Float](repeating: 0, count: self.bandCount)
        }
        DispatchQueue.main.async { [weak self] in
            self?.json = nil
            self?.level = 0
            self?.bands = Array(repeating: 0, count: 64)
        }
    }

    /// Thread-safe; called from the audio capture queues.
    func push(_ samples: [Float], rate: Double) {
        lock.lock()
        sampleRate = rate
        ring.append(contentsOf: samples)
        if ring.count > n { ring.removeFirst(ring.count - n) }
        lock.unlock()
    }

    private func compute() {
        lock.lock()
        var buf = ring
        let sr = sampleRate
        lock.unlock()
        if buf.count < n { buf = [Float](repeating: 0, count: n - buf.count) + buf }

        var rms: Float = 0
        vDSP_rmsqv(buf, 1, &rms, vDSP_Length(n))

        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(buf, 1, window, 1, &windowed, 1, vDSP_Length(n))

        let half = n / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 11, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }

        let fmin: Float = 30
        let fmax = Float(min(16000.0, sr / 2.0 - 1))
        let binHz = Float(sr) / Float(n)
        var bands = [Float](repeating: 0, count: bandCount)
        for i in 0..<bandCount {
            let f0 = fmin * powf(fmax / fmin, Float(i) / Float(bandCount))
            let f1 = fmin * powf(fmax / fmin, Float(i + 1) / Float(bandCount))
            let b0 = min(half - 2, max(1, Int(f0 / binHz)))
            let b1 = max(b0, min(half - 1, Int(f1 / binHz)))
            var peak: Float = 0
            for b in b0...b1 { peak = max(peak, mags[b]) }
            let amp = peak / Float(n) * 4
            let db = 20 * log10f(max(amp, 1e-7))
            var v = (db + 75) / 60
            v += Float(i) / Float(bandCount) * 0.12      // gentle high-frequency tilt
            v = min(1, max(0, v))
            let prev = smoothed[i]
            smoothed[i] = v > prev ? prev * 0.35 + v * 0.65 : prev * 0.86 + v * 0.14
            bands[i] = smoothed[i]
        }

        let wave: [Float] = (0..<64).map { max(-1, min(1, buf[n - 1024 + $0 * 16])) }

        func avg(_ a: Int, _ b: Int) -> Float { bands[a..<b].reduce(0, +) / Float(b - a) }
        func list(_ a: [Float]) -> String { a.map { String(format: "%.3f", $0) }.joined(separator: ",") }
        let lv = min(1, rms * 4)

        let out = "{\"b\":[\(list(bands))],\"w\":[\(list(wave))],\"l\":\(String(format: "%.3f", lv)),"
             + "\"ba\":\(String(format: "%.3f", avg(0, 10))),\"m\":\(String(format: "%.3f", avg(10, 36))),\"t\":\(String(format: "%.3f", avg(36, 64)))}"
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.timer != nil else { return }    // ignore a frame that finished after stop()
            self.json = out
            self.level = lv
            self.bands = bands
        }
    }
}
