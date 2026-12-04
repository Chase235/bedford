import AppKit
import Board
import Design
import Foundation
import Rules
import Testing

@testable import BedfordApp

@MainActor
@Suite("Stage stills")
struct StageRenderTests {
    nonisolated static let sizes: [CGSize] = [CGSize(width: 1512, height: 944), CGSize(width: 1920, height: 1080)]

    private func finish(_ rig: StageRig, _ name: String, size: CGSize) throws -> URL {
        rig.stage.sync()
        rig.stage.boardView.advance(by: 2)
        return try rig.write("stage-\(name)-\(Int(size.width))")
    }

    @Test("A correspondence game on his move", arguments: sizes)
    func correspondence(size: CGSize) async throws {
        let rig = await StageRig(size: size, open: "dm1lowtm")
        let url = try finish(rig, "correspondence", size: size)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("A move placed and not yet sent", arguments: sizes)
    func placed(size: CGSize) async throws {
        let rig = await StageRig(size: size, open: "dm1lowtm")
        let move = rig.model.play!.board.position.move(san: "Qd2")!
        await rig.model.place(move)
        #expect(await eventually { rig.model.play?.board.placedMove != nil })
        _ = try finish(rig, "placed", size: size)
        #expect(rig.stage.statusLine.buttons.map(\.title) == ["Send", "Take back move"])
    }

    @Test("A real-time game with a low clock", arguments: sizes)
    func low(size: CGSize) async throws {
        let rig = await StageRig(size: size, open: "dm0rapid")
        rig.stage.now = { .now + .seconds(620) }
        rig.stage.refreshClocks()
        _ = try finish(rig, "lowclock", size: size)
        #expect(rig.stage.bottomStrip.lowPlateIsShown)
    }

    @Test("An ended game with its plates", arguments: sizes)
    func ended(size: CGSize) async throws {
        let rig = await StageRig(size: size, open: "dm0rapid")
        await rig.model.perform(.resign)
        #expect(await eventually { rig.model.play?.result != nil })
        _ = try finish(rig, "ended", size: size)
        #expect(rig.stage.statusLine.content.isResult)
        #expect(!rig.stage.boardView.model.resultPlates.isEmpty)
    }

    @Test("The board turned", arguments: sizes)
    func turned(size: CGSize) async throws {
        let rig = await StageRig(size: size, open: "dm1lowtm")
        rig.model.flipBoard()
        _ = try finish(rig, "turned", size: size)
    }

    @Test("Day", arguments: sizes)
    func day(size: CGSize) async throws {
        let rig = await StageRig(size: size, appearance: .day, open: "dm1lowtm")
        _ = try finish(rig, "day", size: size)
    }

    @Test("Calm mode", arguments: sizes)
    func calm(size: CGSize) async throws {
        let rig = await StageRig(size: size, open: "dm1lowtm")
        rig.model.toggleRail()
        _ = try finish(rig, "calm", size: size)
        #expect(rig.stage.railContainer.isHidden)
    }

    @Test("The overview's place, empty")
    func overview() async throws {
        let rig = await StageRig()
        _ = try finish(rig, "overview", size: CGSize(width: 1512, height: 944))
    }
}
