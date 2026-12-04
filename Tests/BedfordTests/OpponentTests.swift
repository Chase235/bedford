import AppKit
import Foundation
import Game
import Lichess
import Testing

@testable import BedfordApp

private let allowedLabels: Set<String> = [
    "Bullet rating", "Blitz rating", "Rapid rating", "Classical rating", "Ultrabullet rating", "Correspondence rating",
    "Games played", "Joined", "Online", "Account", "Score between you",
]

@MainActor
@Suite("About the opponent")
struct OpponentTests {
    private func available(_ model: AppModel) -> Bool { model.command(.aboutOpponent)?.isAvailable == true }

    @Test("The command stands on an open game against a person and on a waiting challenge, and nowhere else")
    func availability() async {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        #expect(await eventually { model.rows.contains { $0.kind == .challenge } })
        #expect(model.opponentSubject == OpponentSubject(name: "Maren", speed: "correspondence"))
        #expect(available(model))
        #expect(model.paletteEntries().contains { $0.id == .aboutOpponent })

        _ = await model.openGame(id: "dm0rapid")
        #expect(await eventually { model.play != nil })
        #expect(model.opponentSubject == OpponentSubject(name: "Brandt", speed: "rapid"))
        #expect(available(model))

        _ = await model.openLocalGame()
        #expect(model.opponentSubject == nil)
        #expect(!available(model))

        let empty = Harness.make(populated: false)
        await empty.model.start()
        #expect(empty.model.opponentSubject == nil && !available(empty.model))

        let out = Harness.make(signedIn: false)
        await out.model.start()
        #expect(!available(out.model))
    }

    @Test("The AI and an anonymous player have no card, and a clock names its speed as Lichess does")
    func subjects() {
        #expect(!AppModel.isNamedPlayer("Lichess AI level 3"))
        #expect(!AppModel.isNamedPlayer("Anonymous") && !AppModel.isNamedPlayer("Anyone") && !AppModel.isNamedPlayer(""))
        #expect(AppModel.isNamedPlayer("Marit"))
        #expect(AppModel.speed(inWords: "challenge · rated · 10+5") == "rapid")
        #expect(AppModel.speed(inWords: "challenge · casual · ½+0") == "bullet")
        #expect(AppModel.speed(inWords: "challenge · casual · 3+2") == "blitz")
        #expect(AppModel.speed(inWords: "challenge · casual · no clock") == nil)
        #expect(AppModel.speed(of: .correspondence(daysPerMove: 3)) == "correspondence")
        #expect(AppModel.speed(of: .realTime(initial: .seconds(1800), increment: .zero)) == "classical")
        #expect(AppModel.speed(of: .none) == nil)
    }

    @Test("One open of the card is three reads about a person, and no game is fetched")
    func reads() async {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        let before = harness.transport.requests.count
        let report = await model.readOpponent(OpponentSubject(name: "Brandt", speed: "rapid"))
        let made = Array(harness.transport.requests.dropFirst(before))
        #expect(made == ["GET /api/user/Brandt", "GET /api/users/status", "GET /api/crosstable/demo/brandt"])
        #expect(report.name == "Brandt")
        #expect(report.failure == nil)
        #expect(report.lines.map(\.label) == [
            "Rapid rating", "Correspondence rating", "Games played", "Joined", "Online", "Score between you",
        ])
        #expect(report.lines[1].value == "1812")

        let titled = await model.readOpponent(OpponentSubject(name: "Marit", speed: "correspondence"))
        #expect(titled.name == "CM Marit")
        #expect(titled.lines.first == OpponentReport.Line(label: "Correspondence rating", value: "1842"))
        #expect(titled.spoken.hasPrefix("CM Marit. Correspondence rating: 1842. "))
        #expect(await model.readOpponent(OpponentSubject(name: "Marit", speed: "correspondence")) == titled)
    }

    @Test("A player Lichess does not know comes back as words, with no lines")
    func unknownPlayer() async {
        let harness = Harness.make()
        await harness.model.start()
        let report = await harness.model.readOpponent(OpponentSubject(name: "Nobody", speed: nil))
        #expect(report.name == "Nobody")
        #expect(report.lines.isEmpty)
        #expect(report.failure?.hasSuffix(".") == true)
    }

    @Test("The report is numbers about a person, from the spec's own examples")
    func report() throws {
        let user = try JSONDecoder().decode(UserProfile.self, from: Data("""
        {"id":"mary","username":"Mary","title":"WNM","createdAt":1791291363230,
        "perfs":{"rapid":{"games":32,"rating":1028,"rd":117,"prog":21,"prov":true},"correspondence":{"games":70,"rating":987,"rd":120,"prog":8}},
        "count":{"all":7042,"rated":5633,"draw":386,"loss":3283,"win":3373,"bookmark":0,"playing":0,"import":0,"me":3}}
        """.utf8))
        let table = Crosstable(users: ["demo": 2.5, "mary": 1.5], nbGames: 4)
        let status = UserStatus(id: "mary", name: "Mary", online: true)
        let full = OpponentReport.make(user: user, status: status, table: table, me: "Demo", speed: "rapid")
        #expect(full.name == "WNM Mary")
        #expect(full.lines.map(\.value) == [
            "1028, provisional", "987", "7,042", "October 2026", "Yes", "You 2.5, Mary 1.5, over 4 games",
        ])
        #expect(Set(full.lines.map(\.label)).isSubset(of: allowedLabels))

        let none = OpponentReport.make(
            user: user, status: nil, table: Crosstable(users: [:], nbGames: 0), me: "demo", speed: nil)
        #expect(none.lines.map(\.label) == ["Correspondence rating", "Games played", "Joined", "Score between you"])
        #expect(none.lines.last?.value == "No finished games yet")
        #expect(OpponentReport.points(753.5) == "753.5" && OpponentReport.points(3) == "3")

        var closed = user
        closed.disabled = true
        let gone = OpponentReport.make(user: closed, status: status, table: nil, me: "demo", speed: nil)
        #expect(gone.lines.contains(OpponentReport.Line(label: "Account", value: "Closed")))
        #expect(!gone.lines.contains { $0.label == "Online" })
    }

    @Test("The card opens from the command, reads once, draws its lines, speaks them, and Done closes it")
    func card() async throws {
        let rig = await StageRig(open: "dm1lowtm")
        await rig.stage.run(.toggleRecord)
        rig.stage.sync()
        #expect(await OpponentCard.present(on: rig.stage))
        #expect(rig.stage.overlays.presented == .opponent)
        let card = try #require(rig.stage.overlays.card as? OpponentCard)
        #expect(card.subject == OpponentSubject(name: "Marit", speed: "correspondence"))
        #expect(card.report?.name == "CM Marit")
        let texts = card.drawn.map(\.text)
        #expect(texts.first == "CM Marit")
        for label in ["Correspondence rating", "Games played", "Joined", "Online", "Score between you", "Escape closes."] {
            #expect(texts.contains(label), "\(label)")
        }
        #expect(card.accessibilityLabel() == "About the opponent")
        #expect((card.accessibilityValue() as? String)?.contains("Correspondence rating: 1842") == true)
        #expect(card.openingFocus is OverlayButton)
        #expect(card.frame.width <= OverlayMetrics.formWidth && rig.stage.bounds.contains(card.frame))
        #expect(rig.harness.transport.count(of: "GET /api/user/") == 1)

        (card.openingFocus as? OverlayButton)?.onPress?()
        #expect(rig.stage.overlays.presented == nil)
    }

    @Test("Before the read lands the card says it is reading")
    func loading() async {
        let harness = Harness.make()
        await harness.model.start()
        _ = await harness.model.openGame(id: "dm1lowtm")
        _ = await eventually { harness.model.play != nil }
        let card = OpponentCard(model: harness.model)
        card.place(in: CGSize(width: 1512, height: 944))
        #expect(!card.isLoaded)
        #expect(card.drawn.map(\.text).contains(OpponentCard.readingWords))
        #expect((card.accessibilityValue() as? String) == "Marit. " + OpponentCard.readingWords)
    }
}
