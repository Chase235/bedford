import Foundation
import Lichess

/// Which part of the form a reason belongs under.
enum NewGameField: Sendable, Hashable {
    case kind, player, time, position
}

/// What the New game form knows before it asks the server anything. The words come from the model's own form and from
/// Lichess's limits, so what the form says and what the model refuses are the same sentence.
struct NewGameFormState: Equatable, Sendable {
    var form: NewGameForm
    var isSignedIn: Bool
    /// Why no sign-in can be offered now, in the rail's words: Lichess is open, or not answering. Nil when signed out.
    var waitingWords: String? = nil
    var gamesInProgress: Int
    /// Why the engine on this Mac is closed, from the lock's practice permit, or nil while it would be granted.
    var engineRefusal: String? = nil

    static let signedOutWords = "This game runs on Lichess. Sign in to start it."

    static let minutes: [Double] = [3, 5, 8, 10, 15, 30]
    static let increments: [Int] = [0, 1, 2, 3, 5, 10]

    func isOn(_ kind: NewGameKind) -> Bool {
        kind == .engine ? engineRefusal == nil : true
    }

    /// Lichess AI and games on this Mac are casual only.
    var offersRated: Bool {
        switch form.kind {
        case .correspondence, .realTime, .namedPlayer: true
        case .ai, .onThisMac, .engine: false
        }
    }

    var usesClockChoice: Bool { form.kind == .namedPlayer || form.kind == .ai }

    var refusal: String? {
        if form.kind == .engine, let engineRefusal { return engineRefusal }
        if form.kind.needsLichess {
            guard isSignedIn else { return waitingWords ?? Self.signedOutWords }
            return form.refusal(gamesInProgress: gamesInProgress)
        }
        return form.refusal(gamesInProgress: 0)
    }

    var canStart: Bool { refusal == nil }

    /// A Lichess kind chosen while signed out. Start then reads Sign in with Lichess and starts the sign-in.
    var needsSignIn: Bool { form.kind.needsLichess && !isSignedIn && waitingWords == nil }

    /// Where the reason sits: under the kind row for an account matter, under the name for a name, else under the clock.
    var refusalField: NewGameField {
        if form.kind == .onThisMac { return .position }
        if form.kind == .engine { return .kind }
        if form.kind.needsLichess {
            if !isSignedIn || NewGameLimits.refusal(gamesInProgress: gamesInProgress) != nil { return .kind }
            if form.kind == .namedPlayer, form.refusal(gamesInProgress: 0, ignoringClock: true) != nil { return .player }
        }
        return .time
    }

    var summary: String {
        switch form.kind {
        case .correspondence: "A seek that any player can take. The game arrives in Active games when someone joins."
        case .realTime: "A seek that stays open while you wait. Rapid or slower only."
        case .namedPlayer: "A challenge to one player, which they can accept or decline."
        case .ai: "A game against the Lichess AI, a machine. It plays at the level you pick."
        case .onThisMac: "Both sides on this board, with no account. Nothing is sent to Lichess."
        case .engine: "A game against the engine on this Mac, a machine. It gives no evaluation and no hint."
        }
    }
}

extension NewGameForm {
    /// The form's own refusal with the clock check left out, to tell a name that is wrong from a clock that is.
    func refusal(gamesInProgress count: Int, ignoringClock: Bool) -> String? {
        guard ignoringClock else { return refusal(gamesInProgress: count) }
        var copy = self
        copy.timeMode = .correspondence
        copy.days = NewGameForm.allowedDays[0]
        if copy.kind == .realTime || copy.kind == .correspondence { return nil }
        return copy.refusal(gamesInProgress: count)
    }
}
