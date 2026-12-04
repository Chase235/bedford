import Board
import Foundation
import Review
import Rules

/// The slider's two scales. Its position runs from 0 to 1.
public enum PaceScale {
    /// A game with clocks: 1 to 256 times real time, logarithmic, with a stop at every power of two.
    public static let multiplierStops: [Double] = [1, 2, 4, 8, 16, 32, 64, 128, 256]
    /// A game without clocks: one move every 8 seconds down to four moves a second, with stops that halve the wait.
    public static let beatStops: [Double] = [8, 4, 2, 1, 0.5, 0.25]
    public static let defaultBeat = 2.0

    public static func multiplier(at position: Double) -> Double {
        pow(2, 8 * min(max(position, 0), 1))
    }

    public static func position(forMultiplier multiplier: Double) -> Double {
        min(max(log2(max(multiplier, 1)) / 8, 0), 1)
    }

    public static func secondsPerMove(at position: Double) -> Double {
        8 * pow(0.25 / 8, min(max(position, 0), 1))
    }

    public static func position(forSecondsPerMove seconds: Double) -> Double {
        min(max(log(seconds / 8) / log(0.25 / 8), 0), 1)
    }

    /// The nearest stop, which is where the slider rests.
    public static func snapped(_ position: Double, hasClocks: Bool) -> Double {
        let count = hasClocks ? multiplierStops.count : beatStops.count
        let steps = Double(count - 1)
        return (min(max(position, 0), 1) * steps).rounded() / steps
    }

    public static func pace(at position: Double, hasClocks: Bool) -> Pace {
        let snapped = snapped(position, hasClocks: hasClocks)
        if hasClocks { return .realTime(multiplier: multiplierStops[Int((snapped * 8).rounded())]) }
        return .beat(secondsPerMove: beatStops[Int((snapped * Double(beatStops.count - 1)).rounded())])
    }

    public static var defaultPosition: Double { position(forSecondsPerMove: defaultBeat) }

    public static func label(for pace: Pace) -> String {
        switch pace {
        case .realTime(let multiplier): multiplier == 1 ? "Real time" : "\(Int(multiplier)) times real time"
        case .beat(let seconds):
            seconds >= 1 ? "One move every \(Int(seconds)) seconds" : "\(Int(1 / seconds)) moves a second"
        }
    }
}

public enum ReplayMode: Sendable, Hashable {
    case review, watch
}

/// The transport at the foot of the record in Watch.
public struct WatchControls: Sendable, Hashable {
    public var hasClocks: Bool
    /// "Clock times from the broadcast" or "No move times were recorded".
    public var kindLine: String
    /// Slider position from 0 to 1, resting on a stop.
    public var speedPosition: Double
    public var speedLabel: String
    public var isPlaying: Bool
    public var isFinished: Bool
}

/// A finished game or a library game, open for stepping through. The view draws this and decides nothing.
public struct ReplayState: Sendable, Hashable {
    public var id: String
    public var mode: ReplayMode
    public var title: String
    /// The players and the year, as Watch's strips and rows show them.
    public var detail: String
    public var board: BoardModel
    public var top: StripState
    public var bottom: StripState
    public var statusLine: String
    public var moves: [MoveRow]
    public var ply: Int
    public var plyCount: Int
    public var watch: WatchControls?
    /// Set only after the player asked, and withdrawn the moment its permit ends.
    public var evaluation: Evaluation?
    public var evaluationLine: String?
    public var isEvaluating: Bool
    /// The opening's name, and what a whole-game pass found.
    public var depth: ReviewDepthState? = nil
}

/// A row of the Watch view, grouped by era.
public struct LibraryRow: Sendable, Hashable, Identifiable {
    public let id: String
    public var title: String
    public var year: Int?
    public var era: String
    public var hasClocks: Bool
    public var finalPosition: Position
    public var lastMove: Move?
}

enum Library {
    static func era(for year: Int?) -> String {
        guard let year else { return "Undated" }
        switch year {
        case ..<1900: return "Before 1900"
        case 1900..<1950: return "1900 to 1949"
        case 1950..<2000: return "1950 to 1999"
        default: return "2000 and later"
        }
    }

    static func year(_ record: GameRecord) -> Int? {
        let date = record.tags["Date"] ?? record.tags["EventDate"] ?? ""
        return Int(date.prefix(4))
    }

    static func rows(_ library: WatchLibrary) -> [LibraryRow] {
        library.games.map { game in
            let record = game.record
            let year = year(record)
            return LibraryRow(
                id: game.id, title: names(record), year: year, era: era(for: year), hasClocks: game.hasClocks,
                finalPosition: record.positions.last ?? record.start, lastMove: record.moves.last?.move
            )
        }
    }

    static func names(_ record: GameRecord) -> String {
        "\(record.tags["White"] ?? "White") v \(record.tags["Black"] ?? "Black")"
    }

    /// "Surname, Forename" and "Surname,F" as a strip shows them: forename first, one space, no comma. A name that
    /// has no comma stands as written.
    static func displayName(_ name: String) -> String {
        guard let comma = name.firstIndex(of: ",") else { return name }
        let surname = name[..<comma].trimmingCharacters(in: .whitespaces)
        let forename = name[name.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        return forename.isEmpty ? surname : forename + " " + surname
    }

    static func detail(_ record: GameRecord) -> String {
        let year = year(record).map(String.init)
        return [names(record), year].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The wait before each move of a Watch game. Review's player keeps its own copy private, and polls the permit while
/// it waits, which the app does not want, so the app paces its own steps.
enum PlaybackDelays {
    static let longest = Duration.seconds(86_400)
    static let defaultBeat = Duration.seconds(2)

    static func delays(for record: GameRecord, pace: Pace) -> [Duration] {
        switch pace {
        case .realTime(let multiplier):
            let divisor = multiplier.isNaN ? 1 : min(max(multiplier, 1), 256)
            return thinkTimes(record).map { min($0 / divisor, longest) }
        case .beat(let seconds):
            let clamped = seconds.isNaN ? 2 : min(max(seconds, 0.125), 8)
            return Array(repeating: .seconds(clamped), count: record.moves.count)
        }
    }

    /// A move's time is the same side's previous clock less its own. A rise, a missing clock or a first move takes the beat.
    private static func thinkTimes(_ record: GameRecord) -> [Duration] {
        record.moves.indices.map { index in
            guard index >= 2, let before = record.moves[index - 2].clock, let after = record.moves[index].clock,
                before >= after else { return defaultBeat }
            return before - after
        }
    }
}
