import Foundation
import Lichess
import Rules

public enum NewGameKind: String, Sendable, Hashable, CaseIterable, Codable {
    case correspondence, realTime, namedPlayer, ai, onThisMac, engine

    public var title: String {
        switch self {
        case .correspondence: "Correspondence seek"
        case .realTime: "Real-time seek"
        case .namedPlayer: "Challenge a player"
        case .ai: "Play Lichess AI"
        case .onThisMac: "On this Mac"
        case .engine: "Engine on this Mac"
        }
    }

    var needsLichess: Bool { self != .onThisMac && self != .engine }
}

/// The clock of a challenge or an AI game, which may be either.
public enum TimeMode: String, Sendable, Hashable, Codable {
    case correspondence, realTime
}

public enum SideChoice: String, Sendable, Hashable, Codable, CaseIterable {
    case white, black, random

    var wire: ColorChoice {
        switch self {
        case .white: .white
        case .black: .black
        case .random: .random
        }
    }
}

/// The form's state. Everything but `rated` is remembered between games.
public struct NewGameForm: Sendable, Hashable, Codable {
    public var kind: NewGameKind = .correspondence
    public var timeMode: TimeMode = .correspondence
    public var days: Int = 3
    public var minutes: Double = 10
    public var increment: Int = 0
    public var color: SideChoice = .random
    public var rated = false
    public var username = ""
    public var aiLevel = 3
    /// A FEN for a game on this Mac. It is not remembered between games.
    public var startFEN = ""

    private enum CodingKeys: String, CodingKey {
        case kind, timeMode, days, minutes, increment, color, rated, username, aiLevel
    }

    public init() {}

    /// The position a game on this Mac starts from, or nil for the usual one.
    public var startPosition: Position? {
        let text = startFEN.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : Position(fen: text)
    }

    var startRefusal: String? {
        let text = startFEN.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, Position(fen: text) == nil else { return nil }
        return "That is not a position Bedford can read. Check the FEN, or clear it to start from the usual position."
    }

    public static let allowedDays = [1, 2, 3, 5, 7, 10, 14]
    public static let aiLevels = 1...8

    /// Seeks and the Mac game fix their own clock. A challenge or an AI game takes either.
    public var effectiveTime: TimeMode {
        switch kind {
        case .correspondence: .correspondence
        case .realTime, .onThisMac, .engine: .realTime
        case .namedPlayer, .ai: timeMode
        }
    }

    /// Why the form cannot start yet, as one line, or nil. Nothing is sent to the server before this is nil.
    public func refusal(gamesInProgress: Int) -> String? {
        if kind == .engine { return Self.aiLevels.contains(aiLevel) ? nil : "Pick a level from 1 to 8." }
        guard kind != .onThisMac else { return startRefusal }
        if let text = NewGameLimits.refusal(gamesInProgress: gamesInProgress) { return text }
        switch kind {
        case .namedPlayer:
            let name = username.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return "Enter the name of the player to challenge." }
            if name.contains(where: { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) {
                return "Lichess names use letters, numbers, hyphens and underscores only."
            }
        case .ai:
            if !Self.aiLevels.contains(aiLevel) { return "Pick a Lichess AI level from 1 to 8." }
        default:
            break
        }
        switch effectiveTime {
        case .correspondence:
            if !Self.allowedDays.contains(days) { return "Days per move can be 1, 2, 3, 5, 7, 10 or 14." }
        case .realTime:
            guard kind != .onThisMac else { return nil }
            if minutes < 0 || increment < 0 { return "The clock cannot be negative." }
            if kind == .realTime { return NewGameLimits.refusal(realTimeMinutes: minutes, increment: increment) }
            let estimate = minutes * 60 + 40 * Double(increment)
            if estimate < 180 {
                return "Bullet games cannot be played here. Lichess counts the increment as 40 seconds a move, and the total must reach 3 minutes."
            }
        }
        return nil
    }

    var request: ChallengeRequest {
        let time: TimeSpec = effectiveTime == .correspondence
            ? .correspondence(days: days)
            : .realTime(limitSeconds: Int(minutes * 60), incrementSeconds: increment)
        return ChallengeRequest(time: time, rated: rated, color: color.wire)
    }
}

public enum NewGameOutcome: Sendable, Hashable {
    case started
    case refused(String)
    /// The server would drop a seek without an error, so the player is asked first.
    case needsConfirmation(String)
    case failed(String)
}

/// Where the last settings are kept.
public protocol SettingsStore: Sendable {
    func loadForm() -> NewGameForm?
    func saveForm(_ form: NewGameForm)
}

public final class MemorySettings: SettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: NewGameForm?

    public init(_ form: NewGameForm? = nil) { stored = form }

    public func loadForm() -> NewGameForm? { lock.withLock { stored } }
    public func saveForm(_ form: NewGameForm) { lock.withLock { stored = form } }
}

public struct DefaultsSettings: SettingsStore {
    private let key = "bedford.newGame"
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func loadForm() -> NewGameForm? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(NewGameForm.self, from: $0) }
    }

    public func saveForm(_ form: NewGameForm) {
        if let data = try? JSONEncoder().encode(form) { defaults.set(data, forKey: key) }
    }
}
