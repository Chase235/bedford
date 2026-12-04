import Design
import Foundation

struct SpringSpec: Sendable, Hashable {
    let stiffness: Double
    let damping: Double

    init(stiffness: Double, damping: Double) {
        self.stiffness = stiffness
        self.damping = damping
    }

    init(_ spring: Spring) {
        switch spring {
        case .physical(let stiffness, let damping):
            self.init(stiffness: stiffness, damping: damping)
        case .perceptual(let duration, let bounce):
            let w = 2 * Double.pi / duration
            self.init(stiffness: w * w, damping: 2 * w * (1 - bounce))
        }
    }

    static let lift = SpringSpec(Motion.lift)
    static let follow = SpringSpec(Motion.follow)
    static let snap = SpringSpec(Motion.snap)
    static let snapThrown = SpringSpec(Motion.snapThrown)
    static let home = SpringSpec(Motion.home)
    static let arrive = SpringSpec(Motion.arrive)
    static let exit = SpringSpec(Motion.exit)
}

/// A new target bends the path from the current position and velocity. Nothing restarts.
struct SpringState: Sendable {
    var x: Double
    var v = 0.0
    var target: Double
    var spec: SpringSpec

    init(_ x: Double, spec: SpringSpec) {
        self.x = x
        target = x
        self.spec = spec
    }

    mutating func step(_ dt: Double) {
        var left = dt
        let h = 1.0 / 480
        while left > 1e-9 {
            let s = min(h, left)
            v += (-spec.stiffness * (x - target) - spec.damping * v) * s
            x += v * s
            left -= s
        }
    }

    func isSettled(_ distance: Double, _ speed: Double) -> Bool {
        abs(x - target) < distance && abs(v) < speed
    }

    mutating func land() {
        x = target
        v = 0
    }

    mutating func cut(to value: Double) {
        x = value
        target = value
        v = 0
    }
}

/// A spring's path from 0 to 1 from rest, sampled once, so a fade can ride the same spring a piece does.
struct SpringResponse: Sendable {
    static let rate = 480.0
    private let samples: [Double]

    init(_ spec: SpringSpec) {
        var state = SpringState(0, spec: spec)
        state.target = 1
        var out: [Double] = []
        while !state.isSettled(0.002, 0.02), out.count < Int(Self.rate) * 4 {
            state.step(1 / Self.rate)
            out.append(state.x)
        }
        samples = out
    }

    var duration: Double { Double(samples.count) / Self.rate }

    func value(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        let i = Int(t * Self.rate)
        return i < samples.count ? samples[i] : 1
    }

    static let exit = SpringResponse(.exit)
}

struct Bezier: Sendable {
    let x1: Double, y1: Double, x2: Double, y2: Double

    static let mark = Bezier(
        x1: Double(Motion.markCurve.x1), y1: Double(Motion.markCurve.y1),
        x2: Double(Motion.markCurve.x2), y2: Double(Motion.markCurve.y2))

    func value(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        var u = t
        for _ in 0..<8 {
            let err = sample(x1, x2, u) - t
            let d = slope(x1, x2, u)
            if abs(d) < 1e-6 { break }
            u -= err / d
        }
        return sample(y1, y2, min(max(u, 0), 1))
    }

    private func sample(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let m = 1 - t
        return 3 * m * m * t * a + 3 * m * t * t * b + t * t * t
    }

    private func slope(_ a: Double, _ b: Double, _ t: Double) -> Double {
        let m = 1 - t
        return 3 * m * m * a + 6 * m * t * (b - a) + 3 * t * t * (1 - b)
    }
}
