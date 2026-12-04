import Foundation

enum SoundSynth {
    static let sampleRate: Double = 48000
    /// Five steps cover three semitones from pawn to king.
    static let weights: [Double] = [0, 0.25, 0.5, 0.75, 1]
    static let variantCount = 8
    static func weightIndex(_ w: Double) -> Int {
        Int((min(1, max(0, w)) * Double(weights.count - 1)).rounded())
    }
    static let maxSeconds = 0.3

    struct Mode { var f: Double; var decay: Double; var gain: Double; var isCheckPartial = false }
    struct Impact {
        var at: Double
        var modes: [Mode]
        var exciteMs: Double
        var noiseGain: Double
        var noiseLP: Double
        var noiseDecay: Double
        var level: Double
        /// A castle's rook keeps its own weight. Nil follows the caller's.
        var fixedWeight: Double? = nil
    }

    static let rookWeight = 0.6
    static let checkPartial = Mode(f: 780, decay: 0.09, gain: 0.3, isCheckPartial: true)
    static let captureLength = 1.0
    // Quieter upper partials keep the capture's body low. The knock's 560 Hz mode carries the high share.
    static let captureMid = 0.6
    static let captureHigh = 0.3
    /// Where the capture's low impact starts, after the knock.
    static let captureImpactOffset = 0.014
    static let captureDrop = pow(2.0, -2.0 / 12.0)

    // The 460 and 700 Hz partials carry the sound on laptop speakers. The 700 Hz one dies fast so it reads as touch, not tone.
    static func body(_ f0: Double, _ dec: Double, scale: Double = 1, mid: Double = 1, high: Double = 1) -> [Mode] {
        [Mode(f: f0 * scale, decay: dec, gain: 1.0),
         Mode(f: 460 * scale, decay: dec * 0.7, gain: 1.5 * mid),
         Mode(f: 700 * scale, decay: dec * 0.3, gain: 0.9 * high),
         Mode(f: f0 * 1.9 * scale, decay: dec * 0.55, gain: 0.5),
         Mode(f: f0 * 3.1 * scale, decay: dec * 0.30, gain: 0.3)]
    }

    static func moveImpact(at: Double = 0, f0: Double = 150, dec: Double = 0.16, level: Double = 0.9) -> Impact {
        Impact(at: at, modes: body(f0, dec), exciteMs: 1.6, noiseGain: 0.4, noiseLP: 900, noiseDecay: 0.025, level: level)
    }

    static func impacts(_ e: SoundEvent, capture: Bool) -> (impacts: [Impact], peakDB: Double) {
        let captureImpacts = [
            Impact(at: 0, modes: [Mode(f: 560, decay: 0.03, gain: 3.0), Mode(f: 720, decay: 0.02, gain: 0.7), Mode(f: 1350, decay: 0.012, gain: 0.4)],
                   exciteMs: 0.8, noiseGain: 0.6, noiseLP: 3200, noiseDecay: 0.012, level: 1.0),
            Impact(at: captureImpactOffset, modes: body(150, 0.16 * captureLength, scale: captureDrop, mid: captureMid, high: captureHigh), exciteMs: 1.6, noiseGain: 0.4,
                   noiseLP: 900 * captureDrop, noiseDecay: 0.03, level: 0.95)]
        switch e {
        case .move where capture, .capture:
            return (captureImpacts, -6)
        case .move:
            return ([moveImpact()], -9)
        case .check:
            var (imps, _) = capture ? (captureImpacts, 0.0) : ([moveImpact()], 0.0)
            imps[imps.count - 1].modes.append(checkPartial)
            return (imps, capture ? -6 : -8)
        case .castle:
            return ([moveImpact(f0: 150, dec: 0.13, level: 0.85),
                     { var i = moveImpact(at: 0.09, f0: 150, dec: 0.13, level: 0.95); i.fixedWeight = rookWeight; return i }()], -8)
        case .end:
            return ([moveImpact(f0: 130, dec: 0.14, level: 0.85),
                     moveImpact(at: 0.13, f0: 97, dec: 0.16, level: 0.95)], -8)
        case .lowTime:
            return ([Impact(at: 0, modes: [Mode(f: 1100, decay: 0.05, gain: 1.0), Mode(f: 400, decay: 0.04, gain: 0.5), Mode(f: 2300, decay: 0.03, gain: 0.4)],
                            exciteMs: 1.0, noiseGain: 0.3, noiseLP: 4000, noiseDecay: 0.01, level: 0.9)], -12)
        }
    }

    static func ringOrigin(_ e: SoundEvent, capture: Bool = false) -> Double {
        switch e {
        case .castle: 0.09
        case .end: 0.13
        default: 0
        }
    }

    // Variant 0 is the plain sound. Fixed offsets keep a render repeatable.
    static let pitchSpread: [Double] = [0, 0.8, -0.6, 0.3, -1, 0.55, -0.25, 1]
    static let levelSpread: [Double] = [0, -0.6, 0.5, -0.9, 0.3, 0.9, -0.3, -0.1]

    static func render(_ event: SoundEvent, weight: Double, variant: Int, capture: Bool = false) -> [Float] {
        mix(event, weight: weight, variant: variant, capture: capture).sound
    }

    static func renderCheckPartial(weight: Double, capture: Bool) -> [Float] {
        mix(.check, weight: weight, variant: 0, capture: capture).partial
    }

    static func mix(_ event: SoundEvent, weight: Double, variant: Int, capture: Bool) -> (sound: [Float], partial: [Float]) {
        let w = min(1, max(0, weight))
        let v = ((variant % variantCount) + variantCount) % variantCount
        let spread = 1 + 0.015 * pitchSpread[v]
        let gainDB = levelSpread[v]
        let (base, targetDB) = impacts(event, capture: capture)
        let sr = sampleRate

        let end = base.map { $0.at + ($0.modes.map { $0.decay }.max() ?? 0.1) * 0.8 }.max()! + 0.03
        let n = Int(min(end, maxSeconds) * sr)
        var out = [Double](repeating: 0, count: n)
        var part = [Double](repeating: 0, count: n)
        let salt = UInt64(SoundEvent.allCases.firstIndex(of: event)! + 1)
        var rng: UInt64 = 0x9E3779B97F4A7C15 &+ UInt64(v + 1) &* 0x2545F4914F6CDD1D &+ salt &* 0x1234567
        func noise() -> Double {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
            return Double(rng % 2_000_001) / 1_000_000.0 - 1.0
        }
        for imp in base {
            let pitch = pow(2.0, -3.0 * (imp.fixedWeight ?? w) / 12.0) * spread
            let start = Int(imp.at * sr)
            let exN = max(2, Int(imp.exciteMs * 0.001 * sr))
            let ex = (0..<exN).map { sin(Double.pi * Double($0) / Double(exN)) }
            for m in imp.modes {
                let wr = 2 * Double.pi * m.f * pitch / sr
                let r = pow(10.0, -3.0 / (m.decay * sr))
                let a1 = 2 * r * cos(wr), a2 = -r * r
                var y1 = 0.0, y2 = 0.0
                let len = n - start
                if len <= 0 { continue }
                for i in 0..<len {
                    let x = i < exN ? ex[i] : 0
                    let y = x * sin(wr) * m.gain + a1 * y1 + a2 * y2
                    y2 = y1; y1 = y
                    out[start + i] += y * imp.level
                    if m.isCheckPartial { part[start + i] += y * imp.level }
                }
            }
            if imp.noiseGain > 0 {
                let lpA = 1 - exp(-2 * Double.pi * imp.noiseLP / sr)
                var lp = 0.0
                let len = min(n - start, Int(imp.noiseDecay * sr))
                for i in 0..<max(0, len) {
                    let env = pow(10.0, -3.0 * Double(i) / (imp.noiseDecay * sr))
                    lp += lpA * (noise() - lp)
                    out[start + i] += lp * env * imp.noiseGain * imp.level
                }
            }
        }
        let fi = Int(0.0005 * sr), fo = Int(0.010 * sr)
        for i in 0..<n {
            var g = 1.0
            if i < fi { g = Double(i) / Double(fi) }
            if i > n - fo { g = Double(n - i) / Double(fo) }
            out[i] *= g
            part[i] *= g
        }
        // One peak per sound keeps every weight equally loud, so only pitch carries the piece.
        let peak = out.reduce(0.0) { max($0, abs($1)) }
        let k = peak > 0 ? pow(10.0, (targetDB + gainDB) / 20.0) / peak : 0
        return (out.map { Float($0 * k) }, part.map { Float($0 * k) })
    }
}
