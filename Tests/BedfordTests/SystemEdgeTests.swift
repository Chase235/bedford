import AppKit
import Testing

@testable import BedfordApp

@MainActor
@Suite("The Mac around the app")
struct SystemEdgeTests {
    @Test("A saved window frame is found where AppKit keeps it, and a missing one is not")
    func savedFrame() throws {
        let suite = "bedford-frame-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!StageWindow.hasSavedFrame(named: "BedfordMain", defaults: defaults))
        defaults.set("100 100 1512 944 0 0 1920 1080 ", forKey: "NSWindow Frame BedfordMain")
        #expect(StageWindow.hasSavedFrame(named: "BedfordMain", defaults: defaults))
        #expect(!StageWindow.hasSavedFrame(named: "BedfordDemo", defaults: defaults))
    }

    @Test("A drag over the window says what a drop will do, and the line comes back when it leaves")
    func dropNote() async {
        let harness = Harness.make(populated: false)
        await harness.model.start()
        let stage = StageView(model: harness.model)
        stage.frame = CGRect(x: 0, y: 0, width: 1512, height: 944)
        stage.sync()
        let before = stage.statusLine.content
        let hidden = stage.statusLine.isHidden
        stage.showDropNote(StageView.dropAccepted)
        #expect(stage.statusLine.content.text == "Drop to open this game in Review.")
        #expect(!stage.statusLine.isHidden)
        stage.showDropNote(StageView.dropRefused)
        #expect(stage.statusLine.content.text == "Only PGN files open here.")
        stage.clearDropNote()
        #expect(stage.statusLine.content == before)
        #expect(stage.statusLine.isHidden == hidden)
        stage.clearDropNote()
        #expect(stage.statusLine.content == before)
    }
}
