import Design
import QuartzCore

extension BoardView {
    private static let filmStart = "filmStart"

    /// Sets each check pulse to its opacity at `time`, in seconds of film. The pulses run on Core Animation, and an
    /// offscreen capture draws a layer's own values and none of its animations.
    public func poseCheckPulses(at time: Double) {
        for tile in stage.card.sublayers ?? [] {
            guard let pulse = tile.animation(forKey: "pulse") as? CAKeyframeAnimation,
                let values = pulse.values as? [Float], let keyTimes = pulse.keyTimes
            else { continue }
            let start = tile.value(forKey: Self.filmStart) as? Double ?? time + max(0, pulse.beginTime - CACurrentMediaTime())
            tile.setValue(start, forKey: Self.filmStart)
            let at = Bezier.mark.value(min(1, max(0, (time - start) / pulse.duration)))
            let next = keyTimes.firstIndex { $0.doubleValue >= at } ?? keyTimes.count - 1
            guard next > 0 else {
                tile.opacity = values[0]
                continue
            }
            let from = keyTimes[next - 1].doubleValue, to = keyTimes[next].doubleValue
            tile.opacity = values[next - 1] + (values[next] - values[next - 1]) * Float((at - from) / (to - from))
        }
    }
}
