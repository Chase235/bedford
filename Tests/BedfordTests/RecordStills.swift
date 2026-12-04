import AppKit
import Design
import FairPlay
import Foundation
import Lichess
import Review
import Testing

@testable import BedfordApp

/// Renders each state of the record offscreen, for reading. The images are written beside the prototype's.
@MainActor
enum StillRig {
    static let recordSize = CGSize(width: 260, height: 520)

    static func recordImage(_ model: AppModel, ink: OverlayInk, name: String) -> CGImage? {
        var record: RecordView?
        let (window, host) = OverlayRender.window(size: CGSize(width: 300, height: 560), ink: ink) { host in
            let view = RecordView(model: model)
            view.ink = ink
            host.addSubview(view)
            view.layOut(in: CGRect(x: 20, y: 20, width: recordSize.width, height: recordSize.height))
            record = view
        }
        withExtendedLifetime((window, record)) {}
        record?.refresh()
        record?.layOut(in: CGRect(x: 20, y: 20, width: recordSize.width, height: recordSize.height))
        guard let image = OverlayRender.image(of: host) else { return nil }
        OverlayRender.write(image, named: name)
        return image
    }

    static func gameStart() throws -> LichessEvent {
        try json(LichessEvent.self, """
        {"type":"gameStart","game":{"fullId":"pm0000000001","gameId":"pm000000","fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1","color":"white","lastMove":"","source":"lobby","status":{"id":20,"name":"started"},"variant":{"key":"standard","name":"Standard"},"speed":"correspondence","perf":"correspondence","rated":false,"hasMoved":false,"opponent":{"id":"zed","username":"Zed","rating":1500},"isMyTurn":true,"secondsLeft":259200,"compat":{"bot":false,"board":true}}}
        """)
    }
}

@MainActor
@Suite("Record stills")
struct RecordStillsTests {
    private static let inks: [(String, OverlayInk)] = [("graphite", OverlayInk(.graphite)), ("day", OverlayInk(.day))]

    @Test("The record in play, in both palettes")
    func play() async throws {
        let harness = Harness.make()
        await harness.model.start()
        #expect(await harness.model.openGame(id: "dm1lowtm"))
        #expect(await eventually { harness.model.play != nil })
        for (name, ink) in Self.inks {
            let image = try #require(StillRig.recordImage(harness.model, ink: ink, name: "record-play-\(name)"))
            #expect(OverlayRender.inkShare(image) > 0.01)
        }
    }

    @Test("The record in review, before and after Evaluate")
    func review() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.step(.back)
        await model.step(.back)
        for (name, ink) in Self.inks {
            _ = try #require(StillRig.recordImage(model, ink: ink, name: "record-review-before-\(name)"))
        }
        await model.requestEvaluation()
        #expect(await eventually { model.replay?.evaluation != nil })
        for (name, ink) in Self.inks {
            _ = try #require(StillRig.recordImage(model, ink: ink, name: "record-review-after-\(name)"))
        }
    }

    @Test("The record in review when the lock refuses")
    func refused() async throws {
        let harness = Harness.make(policy: .lichess, populated: false)
        let model = harness.model
        await model.start()
        #expect(await model.openReview(of: "df01legl") == .opened)
        await model.handle(try StillRig.gameStart())
        await model.requestEvaluation()
        for (name, ink) in Self.inks {
            _ = try #require(StillRig.recordImage(model, ink: ink, name: "record-review-refused-\(name)"))
        }
    }

    @Test("The record in Watch, with clocks and without")
    func watch() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        let model = harness.model
        await model.start()
        await model.loadLibrary()
        #expect(await model.openWatch(id: "a-timed") == .opened)
        for (name, ink) in Self.inks {
            _ = try #require(StillRig.recordImage(model, ink: ink, name: "record-watch-clocks-\(name)"))
        }
        #expect(await model.openWatch(id: "b-plain") == .opened)
        await model.step(.forward)
        for (name, ink) in Self.inks {
            _ = try #require(StillRig.recordImage(model, ink: ink, name: "record-watch-beat-\(name)"))
        }
    }
}
