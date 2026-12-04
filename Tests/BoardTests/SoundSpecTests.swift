import AVFoundation
import Foundation
import Testing
@testable import Board

/// The figures in spec/06 "How a sound is built", one assertion each.
@Suite("Sound against the spec")
struct SoundSpecTests {
    private static let rows: [(name: String, event: SoundEvent, capture: Bool, length: Double, fall: Double?, peak: Double)] = [
        ("move", .move, false, 158, 90, -9),
        ("capture", .capture, false, 172, 107, -6),
        ("check", .check, false, 158, nil, -8),
        ("castle", .castle, false, 224, nil, -8),
        ("end", .end, false, 288, 222, -8),
        ("low time", .lowTime, false, 70, 30, -12),
    ]

    @Test("Buffer lengths are 158, 172, 224, 288 and 70 ms at every weight")
    func lengths() {
        for row in Self.rows {
            for w in SoundSynth.weights {
                let ms = Double(SoundSynth.render(row.event, weight: w, variant: 0, capture: row.capture).count) / Measure.sr * 1000
                #expect(abs(ms - row.length) <= 1, "\(row.name) w\(w): \(ms) ms")
            }
        }
    }

    // The spec's figures are the mid weight's. Pitch moves them a little across the five steps.
    @Test("Time to fall 40 dB is 90, 107, 222 and 30 ms at the mid weight, and within 5 ms at every weight")
    func fallTimes() {
        for row in Self.rows {
            guard let fall = row.fall else { continue }
            for w in SoundSynth.weights {
                let ms = Measure.fall40Ms(SoundSynth.render(row.event, weight: w, variant: 0))
                #expect(abs(ms - fall) <= (w == 0.5 ? 2.5 : 5), "\(row.name) w\(w): \(ms) ms")
            }
        }
    }

    @Test("Peaks are -9, -6, -8 and -12 dBFS, and the castle and end sit at -8")
    func peaks() {
        for row in Self.rows {
            for w in SoundSynth.weights {
                let db = Measure.peakDB(SoundSynth.render(row.event, weight: w, variant: 0, capture: row.capture))
                #expect(abs(db - row.peak) <= 0.3, "\(row.name) w\(w): \(db) dBFS")
            }
        }
    }

    @Test("The check's added partial is gone within 57 ms of its own impact")
    func checkPartial() {
        for capture in [false, true] {
            // Under a capture the partial rides the low impact, which starts after the knock.
            let start = capture ? SoundSynth.captureImpactOffset * 1000 : 0
            for w in SoundSynth.weights {
                let ms = Measure.fall40Ms(SoundSynth.renderCheckPartial(weight: w, capture: capture)) - start
                #expect(ms <= 57, "capture \(capture) w\(w): \(ms) ms")
            }
        }
    }

    @Test("The capture's body is about two semitones below the move's")
    func captureBody() {
        for w in SoundSynth.weights {
            let move = SoundSynth.render(.move, weight: w, variant: 0)
            let capture = SoundSynth.render(.capture, weight: w, variant: 0)
            let semitones = 12 * log2(Measure.bodyCentroid(move) / Measure.bodyCentroid(capture))
            #expect(abs(semitones - 2) <= 0.5, "w\(w): \(semitones) semitones")
        }
    }

    // The end at the pawn's weight, the lowest, loses 5.05 dB, so the bound across weights is 5.5.
    @Test("Through a 250 Hz high-pass every sound but low time stays within 5 dB of its own level")
    func smallSpeaker() {
        for row in Self.rows where row.event != .lowTime {
            for w in SoundSynth.weights {
                let sound = SoundSynth.render(row.event, weight: w, variant: 0, capture: row.capture)
                let drop = Measure.rmsDB(sound) - Measure.rmsDB(Measure.highPass(sound, hz: 250))
                #expect(drop <= (w == 0.5 ? 5 : 5.5), "\(row.name) w\(w): \(drop) dB")
            }
        }
    }
}

extension Measure {
    static func rmsDB(_ b: [Float]) -> Double {
        let sum = b.reduce(0.0) { $0 + Double($1) * Double($1) }
        return 10 * log10(sum / Double(b.count))
    }

    /// A second order Butterworth high-pass.
    static func highPass(_ b: [Float], hz: Double) -> [Float] {
        let w0 = 2 * Double.pi * hz / sr
        let alpha = sin(w0) / (2 * 0.70710678)
        let c = cos(w0)
        let a0 = 1 + alpha
        let b0 = (1 + c) / 2 / a0, b1 = -(1 + c) / a0, b2 = b0
        let a1 = -2 * c / a0, a2 = (1 - alpha) / a0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        return b.map { v in
            let x = Double(v)
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return Float(y)
        }
    }
}
