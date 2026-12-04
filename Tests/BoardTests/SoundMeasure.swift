import AVFoundation
import Foundation
@testable import Board

enum Measure {
    static let sr = SoundSynth.sampleRate

    static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        var len = 2
        while len <= n {
            let ang = -2 * Double.pi / Double(len)
            for i in stride(from: 0, to: n, by: len) {
                for k in 0..<len / 2 {
                    let wr = cos(ang * Double(k)), wi = sin(ang * Double(k))
                    let a = i + k, c = i + k + len / 2
                    let vr = re[c] * wr - im[c] * wi, vi = re[c] * wi + im[c] * wr
                    let ur = re[a], ui = im[a]
                    re[a] = ur + vr; im[a] = ui + vi
                    re[c] = ur - vr; im[c] = ui - vi
                }
            }
            len <<= 1
        }
    }

    /// Magnitude spectrum, zero padded to at least `minimum` bins so peaks resolve finely.
    static func magnitudes(_ b: ArraySlice<Float>, minimum: Int = 0) -> (mags: [Double], binHz: Double) {
        var n = 1
        while n < max(b.count, minimum) { n <<= 1 }
        var re = [Double](repeating: 0, count: n), im = [Double](repeating: 0, count: n)
        for (k, v) in b.enumerated() { re[k] = Double(v) }
        fft(&re, &im)
        return ((0..<n / 2).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }, sr / Double(n))
    }

    /// Share of spectral energy above 300 Hz.
    static func highShare(_ b: [Float]) -> Double {
        let (m, hz) = magnitudes(b[...])
        var all = 0.0, high = 0.0
        for k in 1..<m.count {
            all += m[k] * m[k]
            if Double(k) * hz > 300 { high += m[k] * m[k] }
        }
        return high / all
    }

    /// Spectral centroid of the sound from 15 ms on, Hann windowed, which is the body without the touch.
    static func bodyCentroid(_ b: [Float]) -> Double {
        var tail = Array(b[Int(0.015 * sr)...])
        for i in 0..<tail.count { tail[i] *= Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(tail.count))) }
        let (m, hz) = magnitudes(tail[...])
        var num = 0.0, den = 0.0
        for k in 1..<m.count { num += Double(k) * hz * m[k]; den += m[k] }
        return num / den
    }

    /// The lowest mode's frequency, taken from the strongest bin in a band around it and refined by parabola.
    static func lowMode(_ b: [Float], band: ClosedRange<Double> = 80...230) -> Double {
        let (m, hz) = magnitudes(b[...], minimum: 1 << 18)
        let lo = Int(band.lowerBound / hz), hi = Int(band.upperBound / hz)
        let k = (lo...hi).max { m[$0] < m[$1] }!
        let a = log(m[k - 1]), c = log(m[k]), d = log(m[k + 1])
        return (Double(k) + 0.5 * (a - d) / (a - 2 * c + d)) * hz
    }

    static func peakDB(_ b: [Float]) -> Double {
        20 * log10(Double(b.map { abs($0) }.max() ?? 0))
    }

    /// Milliseconds from the buffer start to the last sample more than 40 dB under the peak.
    static func fall40Ms(_ b: [Float]) -> Double {
        let peak = b.map { abs($0) }.max() ?? 0
        let last = b.lastIndex { abs($0) > peak * 0.01 } ?? 0
        return Double(last) / sr * 1000
    }

    /// Start of the second impact, the first sharp rise in an 8 ms sliding peak envelope after 20 ms. Reads up to 1 ms early.
    static func secondOnsetMs(_ b: [Float]) -> Double? {
        let step = Int(0.001 * sr), win = Int(0.008 * sr)
        let peak = b.map { abs($0) }.max() ?? 0
        var env: [Float] = []
        var i = 0
        while i + win <= b.count { env.append(b[i..<i + win].map { abs($0) }.max()!); i += step }
        for k in 20..<env.count where env[k] > env[k - 1] * 1.3 && env[k] > peak * 0.05 { return Double(k + 7) }
        return nil
    }
}

@MainActor
final class FakeBackend: SoundBackend {
    var starts = 0
    var pauses = 0
    var scheduled: [AVAudioPCMBuffer] = []
    var haptics: [Haptic] = []
    func start() -> Bool { starts += 1; return true }
    func pause() { pauses += 1 }
    func schedule(_ buffer: AVAudioPCMBuffer) { scheduled.append(buffer) }
    func haptic(_ kind: Haptic) { haptics.append(kind) }
}

final class FakeDevice: OutputBufferDevice, @unchecked Sendable {
    var frames: UInt32
    var writes: [UInt32] = []
    init(frames: UInt32) { self.frames = frames }
    func read() -> (device: UInt32, frames: UInt32)? { (1, frames) }
    func write(device: UInt32, frames: UInt32) { self.frames = frames; writes.append(frames) }
}

/// An idle timer that fires only when the test moves its clock.
@MainActor
final class ManualTimer: IdleTimer {
    private var now = 0.0
    private var deadline: Double?
    private var handler: (@MainActor () -> Void)?
    var isArmed: Bool { deadline != nil }

    func arm(after seconds: TimeInterval, fire: @escaping @MainActor () -> Void) {
        deadline = now + seconds
        handler = fire
    }

    func cancel() {
        deadline = nil
        handler = nil
    }

    func advance(by seconds: TimeInterval) {
        now += seconds
        if let deadline, now >= deadline, let handler {
            cancel()
            handler()
        }
    }
}
