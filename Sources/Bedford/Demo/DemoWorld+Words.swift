import Foundation

/// The demo's chat rooms, and the one opponent who leaves a game.
struct DemoWords {
    struct Line: Sendable, Hashable {
        var user: String
        var text: String
    }

    var rooms: [String: [Line]] = DemoWords.recorded
    /// Seconds until the win can be claimed, for a game whose opponent has left.
    var away: [String: Int] = [:]

    static let recorded: [String: [Line]] = [
        "dm1lowtm": [
            Line(user: "Marit", text: "Hello. Good luck."), Line(user: DemoData.me, text: "You too."),
            Line(user: "Marit", text: "I am travelling this week, so my moves may come late."),
        ],
        "dm0rapid": [Line(user: "Brandt", text: "Have a good game.")],
        "dm3okafo": [Line(user: "lichess", text: "Draw offer declined")],
    ]

    /// Brandt plays his two recorded replies and then leaves, so a claim can be seen.
    static let leaver = "dm0rapid"
    static let countdown = [4, 2, 0]
    static let step = Duration.seconds(2)
    static let chatLimit = 140
}

extension DemoWorld {
    private func line(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    func chat(id: String) -> Data {
        let rows = (words.rooms[id] ?? []).map { ["text": $0.text, "user": $0.user] }
        return (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])) ?? Data("[]".utf8)
    }

    /// A line said in the player room comes back on the game stream, as it does on Lichess.
    func say(id: String, room: String?, text: String) -> Reply {
        guard room == "player", !text.isEmpty, text.count <= DemoWords.chatLimit else {
            return .error(400, "The demo could not post that message")
        }
        words.rooms[id, default: []].append(DemoWords.Line(user: DemoData.me, text: text))
        yield(line(["type": "chatLine", "room": "player", "username": DemoData.me, "text": text]), to: id)
        return .ok
    }

    /// What a stream opened now is told after the whole game: that the opponent is still away.
    func wordsLines(onOpening id: String) -> [String] {
        words.away[id].map { [goneLine($0)] } ?? []
    }

    private func goneLine(_ seconds: Int) -> String {
        line(["type": "opponentGone", "gone": true, "claimWinInSeconds": seconds])
    }

    /// True when the opponent of this game leaves in place of a reply.
    func leaves(_ id: String) -> Bool {
        guard id == DemoWords.leaver else { return false }
        if words.away[id] == nil { countDown(id, at: 0) }
        return true
    }

    private func countDown(_ id: String, at index: Int) {
        guard DemoWords.countdown.indices.contains(index) else { return }
        if index > 0, words.away[id] == nil { return }
        let seconds = DemoWords.countdown[index]
        words.away[id] = seconds
        yield(goneLine(seconds), to: id)
        guard seconds > 0 else { return }
        scheduleNewGame(after: DemoWords.step) { await $0.countDown(id, at: index + 1) }
    }

    func claim(id: String, win: Bool) -> Reply {
        guard words.away[id] == 0 else {
            return .error(400, win ? "This is not the time to claim victory" : "This is not the time to claim draw")
        }
        let reply = end(id: id, status: win ? "timeout" : "draw", playerWins: win)
        if case .ok = reply { words.away[id] = nil }
        return reply
    }
}
