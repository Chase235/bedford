import AppKit
import Design
import Foundation
import Game
import Lichess
import Rules
import Testing

@testable import BedfordApp

@MainActor
private func opened(_ id: String, _ harness: Harness) async -> AppModel {
    let model = harness.model
    await model.start()
    _ = await model.openGame(id: id)
    _ = await eventually { model.play != nil }
    return model
}

private func chatLine(_ name: String, _ text: String, room: String = "player") throws -> GameStreamEvent {
    let body = try JSONSerialization.data(withJSONObject: ["type": "chatLine", "room": room, "username": name, "text": text])
    return try JSONDecoder().decode(GameStreamEvent.self, from: body)
}

private func gone(_ seconds: Int?) throws -> GameStreamEvent {
    let text = seconds.map { #"{"type":"opponentGone","gone":true,"claimWinInSeconds":\#($0)}"# } ?? #"{"type":"opponentGone","gone":false}"#
    return try JSONDecoder().decode(GameStreamEvent.self, from: Data(text.utf8))
}

@MainActor
@Suite("Chat on a game")
struct ChatTests {
    @Test("Opening a game reads its room once, and the opponent's latest line sits in Moves' foot")
    func readsTheRoom() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        #expect(model.words.chat.map(\.isMine) == [false, true, false])
        #expect(model.play?.words.chat == "Marit: I am travelling this week, so my moves may come late.")
        #expect(harness.transport.count(of: "GET /api/board/game/dm1lowtm/chat") == 1)
        let plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: nil)
        #expect(plan.words.chat == model.play?.words.chat)
        #expect(plan.words.lines.map(\.color) == [.textDim])
        #expect(model.command(.chat)?.isAvailable == true)
    }

    @Test("A line said goes to the player room, comes back on the stream, and the foot keeps the opponent's line")
    func says() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        await model.sendChat("Safe travels.")
        #expect(await eventually { model.words.chat.count == 4 })
        #expect(model.words.chat.last == ChatEntry(name: "demo", text: "Safe travels.", isMine: true, isSystem: false))
        #expect(model.play?.words.chat?.hasPrefix("Marit:") == true)
        #expect(harness.transport.count(of: "POST /api/board/game/dm1lowtm/chat") == 1)
        #expect(!harness.transport.requests.contains { $0.contains("/api/game/") })
    }

    @Test("Off hides every message, reads none and sends none, and On reads the room again")
    func off() async throws {
        let harness = Harness.make()
        harness.model.setChat(on: false)
        let model = await opened("dm1lowtm", harness)
        await settle()
        model.takeWords(try chatLine("Marit", "Are you there?"), from: "dm1lowtm")
        await model.sendChat("Hello")
        await settle()
        #expect(model.words.chat.isEmpty)
        #expect(model.play?.words.chat == nil)
        #expect(model.command(.chat)?.isAvailable == false)
        #expect(!harness.transport.requests.contains { $0.hasSuffix("/chat") })

        model.setChat(on: true)
        #expect(await eventually { model.words.chat.count == 3 })
        model.setChat(on: false)
        #expect(model.words.chat.isEmpty)
        #expect(model.play?.words.chat == nil)
    }

    @Test("The choice is kept across launches, and is On until the player says otherwise")
    func kept() throws {
        let defaults = UserDefaults(suiteName: "bedford.tests.\(UUID().uuidString)")!
        #expect(Harness.make(defaults: defaults).model.words.chatIsOn)
        Harness.make(defaults: defaults).model.setChat(on: false)
        #expect(Harness.make(defaults: defaults).model.words.chatIsOn == false)
        #expect(Harness.make().model.words.chatIsOn)
    }

    @Test("Chat is plain text: no line breaks or control characters, 140 characters, and the players' room only")
    func plain() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        model.takeWords(try chatLine("Marit", "one\ntwo\u{07}three\t" + String(repeating: "x", count: 300)), from: "dm1lowtm")
        let last = try #require(model.words.chat.last)
        #expect(last.text.hasPrefix("one two three"))
        #expect(last.text.count == 140)
        #expect(!last.text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        model.takeWords(try chatLine("Someone", "Qh5 wins", room: "spectator"), from: "dm1lowtm")
        #expect(model.words.chat.count == 4)
        model.takeWords(try chatLine("lichess", "Draw offered"), from: "dm1lowtm")
        #expect(model.words.chat.last?.isSystem == true)
        #expect(model.play?.words.chat?.hasPrefix("Marit: one two three") == true)
        model.takeWords(try chatLine("Marit", "late"), from: "dm0rapid")
        #expect(model.words.chat.count == 5)
    }

    @Test("Closing the game forgets its words, and a game on this Mac has none")
    func closes() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        await model.closeGame()
        #expect(model.words == WordsState())
        #expect(await model.openLocalGame())
        #expect(await eventually { model.play != nil })
        #expect(model.command(.chat)?.isAvailable == false)
        #expect(model.command(.gameNote)?.isAvailable == false)
        #expect(model.play?.words == FootWords())
    }

    @Test("The chat card lists the room as plain lines, holds the field to 140 and sends on Return")
    func card() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        let host = OverlayHost(model: model, settings: OverlaySettings(defaults: nil))
        host.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        await model.run(.chat)
        #expect(await eventually { host.presented == .chat })
        let card = try #require(host.card as? WordsCard)
        #expect(card.title == "Chat with Marit")
        #expect(card.accessibilityLabel() == "Chat with Marit")
        #expect(card.lines == ["Marit: Hello. Good luck.", "demo: You too.", "Marit: I am travelling this week, so my moves may come late."])
        #expect(card.tabStops.count == 1)
        card.entry.text = String(repeating: "a", count: 200)
        card.entry.onChange?(card.entry.text)
        #expect(card.entry.text.count == 140)
        card.entry.text = "Thanks."
        card.commit()
        #expect(card.entry.text.isEmpty)
        #expect(await eventually { model.words.chat.count == 4 })
        #expect(await eventually { card.lines.last == "demo: Thanks." })
        #expect(host.presented == .chat)
        host.dismiss()
        #expect(host.presented == nil)
    }

    @Test("Each line of words adds one row to the foot, the buttons stay on one line, and VoiceOver reads both", arguments: [200, 218, 320])
    func footHeight(width: Int) async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        model.setNote("Castle long.")
        let view = RecordView(model: model)
        view.layOut(in: CGRect(x: 0, y: 0, width: CGFloat(width), height: 400))
        view.layoutSubtreeIfNeeded()
        let frames = try [GameActionKind.offerDraw, .askTakeback, .resign].map { try #require(view.foot.button(for: $0)).frame }
        #expect(Set(frames.map(\.minY)).count == 1)
        #expect(!view.foot.isCompact)
        let pad = RecordMetrics.footPad(width: CGFloat(width))
        let row = view.foot.ink.wrappedHeight("X", role: OverlayRoles.label, width: 100)
        let bare = pad / 2 + RecordMetrics.buttonHeight + OverlayMetrics.labelGap + row + pad
        #expect(view.foot.frame.height == bare + 2 * (OverlayMetrics.labelGap + row))
        #expect(view.foot.accessibilityValue() as? String == "Chat. Marit: I am travelling this week, so my moves may come late. Your note. Castle long.")
    }

    @Test("A line said after the game has ended still shows, read back from the room")
    func afterTheEnd() async throws {
        let harness = Harness.make()
        let model = await opened("dm0rapid", harness)
        #expect(await eventually { model.words.chat.count == 1 })
        await model.perform(.resign)
        #expect(await eventually { model.play?.result != nil })
        #expect(model.command(.chat)?.isAvailable == true)
        await model.sendChat("Good game.")
        #expect(await eventually { model.words.chat.map(\.text) == ["Have a good game.", "Good game."] })
    }

    @Test("Settings carries one Chat row, On or Off")
    func settingsRow() async throws {
        let harness = Harness.make()
        let card = SettingsCard(model: harness.model, settings: OverlaySettings(defaults: nil))
        #expect(card.tabStops.count == 12)
        card.perform(chat: false)
        #expect(harness.model.words.chatIsOn == false)
        card.perform(chat: true)
        #expect(harness.model.words.chatIsOn)
    }
}

@MainActor
@Suite("A note for a game")
struct NoteTests {
    @Test("A note is kept for its game, its first line sits in the foot in textFaint, and nothing is sent")
    func keeps() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        #expect(await eventually { model.words.chat.count == 3 })
        let before = harness.transport.requests.count
        #expect(model.command(.gameNote)?.isAvailable == true)
        model.setNote("  Castle long.\nThen push the g pawn.  ")
        #expect(model.words.note == "Castle long.\nThen push the g pawn.")
        #expect(model.play?.words.note == "Castle long.")
        let plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: nil)
        #expect(plan.words.lines.map(\.color) == [.textDim, .textFaint])
        #expect(plan.words.spoken?.contains("Your note. Castle long.") == true)

        #expect(await model.openGame(id: "dm2danve"))
        #expect(await eventually { model.play?.gameID == "dm2danve" })
        #expect(model.words.note.isEmpty)
        #expect(model.play?.words.note == nil)
        #expect(await model.openGame(id: "dm1lowtm"))
        #expect(await eventually { model.play?.gameID == "dm1lowtm" })
        #expect(model.play?.words.note == "Castle long.")
        model.setNote("")
        #expect(model.play?.words.note == nil)
        await settle()
        let after = harness.transport.requests.dropFirst(before)
        #expect(!after.contains { $0.hasPrefix("POST") || $0.contains("note") })
    }

    @Test("A game on the clock takes no note")
    func realTime() async throws {
        let harness = Harness.make()
        let model = await opened("dm0rapid", harness)
        #expect(model.command(.gameNote)?.isAvailable == false)
        model.setNote("Play the French exchange.")
        #expect(model.words.note.isEmpty)
        #expect(model.play?.words.note == nil)
    }

    @Test("The note card opens with the note, keeps it on Return and closes")
    func card() async throws {
        let harness = Harness.make()
        let model = await opened("dm1lowtm", harness)
        model.setNote("Watch the d5 square.")
        let host = OverlayHost(model: model, settings: OverlaySettings(defaults: nil))
        host.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        host.present(.note)
        let card = try #require(host.card as? WordsCard)
        #expect(card.title == "Note for this game")
        #expect(card.entry.text == "Watch the d5 square.")
        #expect(card.lines.isEmpty)
        card.entry.text = "Watch the d5 square. Trade the bishops."
        card.commit()
        #expect(model.words.note == "Watch the d5 square. Trade the bishops.")
        #expect(host.presented == nil)
    }

    @Test("Notes on disk are one file, read back by a new store, and an empty note is removed")
    func file() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bedford-notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Bedford/notes.json")
        let store = FileNotes(file: file)
        #expect(store.note(for: "abcdefgh").isEmpty)
        store.setNote("Castle long.", for: "abcdefgh")
        store.setNote("Hold the centre.", for: "ijklmnop")
        #expect(FileNotes(file: file).note(for: "abcdefgh") == "Castle long.")
        store.setNote("", for: "abcdefgh")
        let kept = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        #expect(kept == ["ijklmnop": "Hold the centre."])
        #expect(FileNotes.standardFile.path.hasSuffix("Application Support/Bedford/notes.json"))
    }

    @Test("The demo and every test keep notes in memory")
    func memory() {
        #expect(Harness.make().model.services.notes is MemoryNotes)
        #expect(AppModel.demo().services.notes is MemoryNotes)
    }
}

@MainActor
@Suite("An opponent who left")
struct OpponentGoneTests {
    /// Brandt answers twice from the record and leaves on the third move.
    private func brandtLeaves(_ harness: Harness) async throws -> AppModel {
        let model = await opened("dm0rapid", harness)
        #expect(await eventually { model.play?.plyCount == 12 })
        for (san, count) in [("Qg4", 13), ("Nf3", 15), ("Bd3", 17)] {
            let move = try #require(model.play?.board.position.move(san: san))
            await model.place(move)
            #expect(await eventually { model.play?.plyCount == count })
            #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
            harness.clock.advance(by: .seconds(1))
            if count < 17 { #expect(await eventually { model.play?.plyCount == count + 1 }) }
        }
        return model
    }

    private func step(_ harness: Harness) async {
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(2)) })
        harness.clock.advance(by: .seconds(2))
    }

    @Test("The status line counts the seconds in words, then offers Claim win on a hold and Claim draw on a press")
    func countsThenOffers() async throws {
        let harness = Harness.make()
        let model = try await brandtLeaves(harness)
        #expect(await eventually { model.play?.statusLine == "Brandt left. A win can be claimed in 4 seconds." })
        #expect(model.play?.actions.contains { $0.kind == .claimWin } == false)
        #expect(model.command(.claimWin)?.isAvailable == false)
        await step(harness)
        #expect(await eventually { model.play?.statusLine == "Brandt left. A win can be claimed in 2 seconds." })
        await step(harness)
        #expect(await eventually { model.play?.statusLine == "Brandt left. Claim a win or a draw, or wait." })
        let play = try #require(model.play)
        #expect(play.actions.first { $0.kind == .claimWin } == GameAction(kind: .claimWin, title: "Claim win", isEnabled: true, hold: Motion.hold))
        #expect(play.actions.first { $0.kind == .claimDraw } == GameAction(kind: .claimDraw, title: "Claim draw", isEnabled: true, hold: nil))
        #expect(play.actions.first { $0.kind == .resign }?.hold == play.actions.first { $0.kind == .claimWin }?.hold)
        #expect(model.command(.claimWin)?.isAvailable == true)
        #expect(model.command(.claimDraw)?.isAvailable == true)
        let foot = RecordFootPlan.make(surface: model.surface, play: play, replay: nil)
        #expect(!foot.actions.contains { $0.kind == .claimWin || $0.kind == .claimDraw })
    }

    @Test("Claiming the win ends the game for the player")
    func claimsWin() async throws {
        let harness = Harness.make()
        let model = try await brandtLeaves(harness)
        await step(harness)
        await step(harness)
        #expect(await eventually { model.command(.claimWin)?.isAvailable == true })
        await model.run(.claimWin)
        #expect(await eventually { model.play?.result != nil })
        #expect(model.play?.result?.outcome == .win(.white))
        #expect(model.play?.actions.contains { $0.kind == .claimWin || $0.kind == .claimDraw } == false)
        #expect(harness.transport.count(of: "POST /api/board/game/dm0rapid/claim-victory") == 1)
    }

    @Test("Claiming the draw ends the game as a draw")
    func claimsDraw() async throws {
        let harness = Harness.make()
        let model = try await brandtLeaves(harness)
        await step(harness)
        await step(harness)
        #expect(await eventually { model.command(.claimDraw)?.isAvailable == true })
        await model.perform(.claimDraw)
        #expect(await eventually { model.play?.result != nil })
        #expect(model.play?.result?.outcome == .draw)
        #expect(harness.transport.count(of: "POST /api/board/game/dm0rapid/claim-draw") == 1)
    }

    @Test("A claim made before the count ends is refused, and nothing is offered on the player's own move")
    func tooEarly() async throws {
        let harness = Harness.make()
        let model = await opened("dm0rapid", harness)
        await #expect(throws: LichessError.self) { try await model.client.claimVictory(gameID: "dm0rapid") }
        model.takeWords(try gone(0), from: "dm0rapid")
        #expect(model.play?.statusLine == "Brandt left the game.")
        #expect(model.play?.actions.contains { $0.kind == .claimWin } == false)
        model.takeWords(try gone(nil), from: "dm0rapid")
        #expect(model.play?.statusLine == "Your move")
    }

    @Test("A move after the stream's word means the opponent is back")
    func backAfterAMove() async throws {
        let harness = Harness.make()
        let model = await opened("dm0rapid", harness)
        let move = try #require(model.play?.board.position.move(san: "Qg4"))
        await model.place(move)
        #expect(await eventually { model.play?.plyCount == 13 })
        model.takeWords(try gone(0), from: "dm0rapid")
        #expect(model.play?.actions.contains { $0.kind == .claimWin } == true)
        #expect(await eventually { harness.clock.pendingDeadlines.contains(.seconds(1)) })
        harness.clock.advance(by: .seconds(1))
        #expect(await eventually { model.play?.plyCount == 14 })
        #expect(model.play?.actions.contains { $0.kind == .claimWin } == false)
        #expect(model.play?.statusLine == "Your move")
    }

    @Test("The status line draws both claims as buttons, and the command asks before it claims")
    func stage() async throws {
        let rig = await StageRig(open: "dm0rapid")
        let model = rig.model
        let move = try #require(model.play?.board.position.move(san: "Qg4"))
        await model.place(move)
        #expect(await eventually { model.play?.plyCount == 13 })
        model.takeWords(try gone(0), from: "dm0rapid")
        rig.stage.sync()
        let content = rig.stage.statusLine.content
        #expect(content.text == "Brandt left. Claim a win or a draw, or wait.")
        #expect(content.actions.map(\.id) == ["claimWin", "claimDraw"])
        #expect(content.actions.map(\.hold) == [Motion.hold, nil])
        #expect(rig.stage.statusLine.buttons.map { $0.accessibilityLabel() ?? "" }.allSatisfy { !$0.isEmpty })

        await rig.stage.run(.claimWin)
        let asking = rig.stage.statusLine.content
        #expect(asking.text == "Claim the win? Hold the button or Return for one second.")
        #expect(asking.actions.map(\.id) == ["ask.confirm", "ask.cancel"])
        #expect(asking.actions.first?.hold == Motion.hold)
        #expect(rig.harness.transport.count(of: "POST /api/board/game/dm0rapid/claim-victory") == 0)
    }

    @Test("The menu and the palette carry the four commands, with no key of their own")
    func commands() {
        let model = Harness.make().model
        let titles = [CommandID.chat, .gameNote, .claimWin, .claimDraw].map { model.command($0)?.title }
        #expect(titles == ["Chat", "Note for this game", "Claim win", "Claim draw"])
        #expect([CommandID.chat, .gameNote, .claimWin, .claimDraw].allSatisfy { model.command($0)?.shortcut == nil })
        #expect([CommandID.chat, .gameNote, .claimWin, .claimDraw].allSatisfy { model.command($0)?.isAvailable == false })
    }
}
