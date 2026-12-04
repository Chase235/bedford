/// Low-time rules from spec/04 Clocks. Real time is Lichess's rule and correspondence is Bedford's own.
public enum ClockRules {
    public static func realTimeLowThreshold(initial: Duration) -> Duration {
        if initial >= .seconds(60) {
            return min(.seconds(60), max(.seconds(10), initial / 8))
        }
        return max(.seconds(2), initial / 5)
    }

    public static func correspondenceLowThreshold(period: Duration) -> Duration {
        max(.seconds(6 * 3600), period / 8)
    }

    public static func isLowRealTime(remaining: Duration, initial: Duration) -> Bool {
        remaining < realTimeLowThreshold(initial: initial)
    }

    public static func isLowCorrespondence(remaining: Duration, period: Duration) -> Bool {
        remaining < correspondenceLowThreshold(period: period)
    }

    public static func showsTenths(remaining: Duration) -> Bool {
        remaining < .seconds(10)
    }
}
