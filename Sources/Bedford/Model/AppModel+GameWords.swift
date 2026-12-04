import Design
import Foundation
import Game
import Lichess

extension AppModel {
    static let chatOffKey = "bedford.chatOff"

    // Following a game's words

    /// Starts reading the open game's chat and opponent-gone lines. A game on this Mac has neither.
    func followWords(_ source: any GameSource, id: String, isLocal: Bool) {
        wordsFeed?.cancel()
        wordsFeed = nil
        words = WordsState(gameID: id, chatIsOn: words.chatIsOn, note: isLocal ? "" : services.notes.note(for: id))
        guard !isLocal, let live = source as? LichessGame else { return }
        let lines = live.words
        wordsFeed = Task { [weak self] in
            for await event in lines { self?.takeWords(event, from: id) }
        }
        readChat(of: id)
    }

    func endWords() {
        wordsFeed?.cancel()
        wordsFeed = nil
        words = WordsState(chatIsOn: words.chatIsOn)
    }

    func takeWords(_ event: GameStreamEvent, from id: String) {
        guard open?.id == id, words.gameID == id else { return }
        switch event {
        case .chatLine(let line):
            guard words.chatIsOn, line.room == "player" else { return }
            words.chat.append(entry(name: line.username, text: line.text))
            if words.chat.count > WordsText.chatKept { words.chat.removeFirst(words.chat.count - WordsText.chatKept) }
        case .opponentGone(let gone):
            words.away = gone.gone
                ? OpponentAway(seconds: gone.claimWinInSeconds.map { max(0, $0) }, ply: snapshot?.moves.count ?? 0) : nil
        default:
            return
        }
        rebuildPlay()
    }

    private func entry(name: String, text: String) -> ChatEntry {
        let plain = WordsText.plain(name, limit: 30)
        return ChatEntry(
            name: plain, text: WordsText.plain(text, limit: LichessClient.chatLimit),
            isMine: !username.isEmpty && plain.lowercased() == username.lowercased(), isSystem: plain.lowercased() == "lichess")
    }

    // Chat

    /// Reads the room once, so a line said before the game was opened shows. Lines that came in while the read was
    /// on its way are not shown twice. `whole` takes the room as read, for a game whose stream has ended.
    private func readChat(of id: String, whole: Bool = false) {
        guard words.chatIsOn else { return }
        Task { [weak self] in
            guard let self, let past = try? await self.client.chat(gameID: id) else { return }
            guard self.words.gameID == id, self.words.chatIsOn else { return }
            let read = past.map { self.entry(name: $0.user, text: $0.text) }
            let live = self.words.chat
            self.words.chat = whole || Array(read.suffix(live.count)) == live ? read : read + live
            self.rebuildPlay()
        }
    }

    /// Off hides every message, reads none and sends none.
    public func setChat(on: Bool) {
        guard on != words.chatIsOn else { return }
        words.chatIsOn = on
        words.chat = []
        words.chatNotice = nil
        defaults?.set(!on, forKey: Self.chatOffKey)
        if on, let id = words.gameID, open?.isLocal == false { readChat(of: id) }
        rebuildPlay()
    }

    /// The open game's time control in the list's words, for the header: "3 days per move", "10+5", or nothing for a
    /// game on this Mac with no clock.
    public var gameTerms: String? {
        guard let control = snapshot?.timeControl else { return nil }
        switch control {
        case .correspondence(let days): return AppModel.daysText(days)
        case .realTime(let initial, let increment):
            return "\(Int(initial.components.seconds) / 60)+\(Int(increment.components.seconds))"
        case .none: return nil
        }
    }

    var opponentName: String? {
        snapshot.flatMap { $0.players[$0.playerSide.opposite]?.name }
    }

    public var canChat: Bool {
        guard case .game = surface, let open, !open.isLocal, play != nil else { return false }
        return words.chatIsOn
    }

    /// Says one line in the player room. It shows when the stream brings it back.
    public func sendChat(_ text: String) async {
        guard canChat, let id = open?.id else { return }
        do {
            try await client.postChat(gameID: id, text: text)
            guard words.gameID == id else { return }
            words.chatNotice = nil
            // A finished game's stream has ended, so the line will not come back on it.
            if snapshot?.result != nil { readChat(of: id, whole: true) }
        } catch {
            if words.gameID == id { words.chatNotice = Words.failure(error) }
        }
    }

    // The note

    /// A note is the player's own words on a correspondence game. A game on the clock takes none, as over the board.
    public var canNote: Bool {
        guard case .game = surface, let open, !open.isLocal, let play else { return false }
        return play.kind == .correspondence
    }

    public func setNote(_ text: String) {
        guard canNote, let id = open?.id else { return }
        let kept = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WordsText.noteLimit))
        services.notes.setNote(kept, for: id)
        words.note = kept
        rebuildPlay()
    }

    // The opponent who left

    func claim(win: Bool) async throws {
        guard let open, !open.isLocal else { return }
        if win { try await client.claimVictory(gameID: open.id) } else { try await client.claimDraw(gameID: open.id) }
    }

    /// The last step of `rebuildPlay`: the foot's two lines, and the line and buttons for an opponent who left.
    func addWordsToPlay(_ snap: GameSnapshot, viewing: Int?) {
        guard var state = play, words.gameID == state.gameID, !state.isLocal else { return }
        var foot = FootWords()
        if words.chatIsOn, let last = words.chat.last(where: { !$0.isMine && !$0.isSystem }) { foot.chat = last.line }
        if state.kind == .correspondence { foot.note = WordsText.firstLine(words.note) }
        state.words = foot
        if let away = words.away, away.ply == snap.moves.count, snap.result == nil, viewing == nil {
            let theirTurn = snap.current.sideToMove != snap.playerSide
            let canClaim = away.seconds == 0 && theirTurn
            if canClaim {
                let busy = snap.sendState == .sending
                state.actions.append(GameAction(kind: .claimWin, title: "Claim win", isEnabled: !busy, hold: Motion.hold))
                state.actions.append(GameAction(kind: .claimDraw, title: "Claim draw", isEnabled: !busy, hold: nil))
            }
            let quiet = statusNote == nil && snap.notice == nil && state.typed.isEmpty && snap.offers == PendingOffers()
                && (snap.sendState == .none || snap.sendState == .sent)
            if quiet {
                let name = snap.players[snap.playerSide.opposite]?.name ?? "Your opponent"
                state.statusLine = WordsText.away(name: name, seconds: away.seconds, canClaim: canClaim)
                state.statusRests = false
            }
        }
        if state != play { play = state }
    }
}
