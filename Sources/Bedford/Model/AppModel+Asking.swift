import Game
import Rules
import Telemetry

enum AskWords {
    static let leave = "Leave this game against the engine? It is not kept."
    static let notLegal = "That is not a legal move."

    static func offerDraw(to name: String) -> String { "Offer a draw to \(name)?" }
    static func askTakeback(of name: String) -> String { "Ask \(name) for a takeback?" }

    static func placedAtQuit(_ san: String) -> String { "\(san) is placed, not sent. Return sends it. Cmd-Q again quits." }
}

extension AppModel {
    /// A draw offer and a takeback request go out on one click and cannot be withdrawn, so each asks first.
    static let askedFirst: Set<GameActionKind> = [.offerDraw, .askTakeback]

    public func ask(_ kind: GameActionKind) {
        guard Self.askedFirst.contains(kind), play?.actions.first(where: { $0.kind == kind })?.isEnabled == true else { return }
        askRequest = kind
    }

    public func takeAskRequest() -> GameActionKind? {
        defer { askRequest = nil }
        return askRequest
    }

    /// How the question names the other side.
    var askedName: String { opponentName ?? "your opponent" }

    // Leaving a game against the engine

    /// An engine game on this Mac with a move in it is not kept, so whatever would close it asks first. True when it
    /// asked, and `again` runs if the player answers Leave.
    func asksBeforeLeaving(_ again: @escaping @MainActor () async -> Void) -> Bool {
        guard !leaveIsAgreed, let open, open.isLocal, open.source is PracticeGame, (snapshot?.moves.count ?? 0) > 0 else {
            return false
        }
        leaveAgain = again
        leaveAsk = true
        return true
    }

    public func leaveGame() async {
        guard leaveAsk, let again = leaveAgain else { return }
        leaveAsk = false
        leaveAgain = nil
        leaveIsAgreed = true
        await again()
        leaveIsAgreed = false
    }

    public func stayInGame() {
        leaveAsk = false
        leaveAgain = nil
    }

    // One line that goes with the next press

    /// A drop or a second click the rules refuse. The line names no square, no reason and no other move.
    public func moveRefused() {
        guard case .game = surface, let play, !play.isViewingEarlier, play.result == nil else { return }
        Telemetry.capture(.moveRefused(surface: surface.screenName))
        statusNote = AskWords.notLegal
        transientNote = AskWords.notLegal
        rebuildPlay()
    }

    /// The next press on the board or the next action takes a transient note away.
    public func dismissNote() {
        guard let note = statusNote, note == transientNote else { return }
        statusNote = nil
        transientNote = nil
        if notice == note { notice = nil }
        rebuildPlay()
    }

    // Quitting

    /// A placed move is held in memory and goes nowhere on a quit. The first Cmd-Q says so and stays, and the next one,
    /// while the line still says it, quits.
    public func shouldQuit() -> Bool {
        guard let snap = snapshot, open != nil, snap.sendState == .placed, let placed = snap.placedMove,
            snap.positions.count >= 2
        else { return true }
        let words = AskWords.placedAtQuit(snap.positions[snap.positions.count - 2].san(for: placed))
        if statusNote == words, transientNote == words { return true }
        lookBack.goLive(count: liveCount(snap))
        statusNote = words
        transientNote = words
        rebuildPlay()
        return false
    }
}
