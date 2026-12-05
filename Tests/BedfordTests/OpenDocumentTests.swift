import AppKit
import Foundation
import Testing

@testable import BedfordApp

private let sampleURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/sample.pgn")

@MainActor
@Suite("A PGN file opened from Finder")
struct OpenDocumentTests {
    @Test("A file that arrives before the list is read waits, then opens in Review through the drop path")
    func waitsThenOpens() async {
        let harness = Harness.make(populated: false)
        let delegate = AppDelegate(model: harness.model)
        delegate.application(NSApplication.shared, open: [URL(string: "app.bedford://oauth?code=x")!, sampleURL])
        #expect(delegate.pendingFile == sampleURL)
        #expect(delegate.pendingSignInLink == URL(string: "app.bedford://oauth?code=x"))
        #expect(harness.model.replay == nil)

        await harness.model.start()
        delegate.sessionStarted = true
        #expect(await delegate.openPendingFile() == .opened)
        #expect(delegate.pendingFile == nil)
        #expect(harness.model.surface == .review("file:sample.pgn"))
        #expect(await delegate.openPendingFile() == nil)
    }

    @Test("With a game in progress the file is refused in the words a dropped file gets")
    func takesTheLock() async {
        let harness = Harness.make()
        let model = harness.model
        await model.start()
        guard case .refused(let dropped) = await model.openPGN(file: sampleURL) else {
            Issue.record("the dropped file opened")
            return
        }
        let delegate = AppDelegate(model: model)
        delegate.sessionStarted = true
        delegate.pendingFile = sampleURL
        #expect(await delegate.openPendingFile() == .refused(dropped))
        #expect(model.fileNotice == dropped)
        #expect(model.replay == nil)
    }

    @Test("A link or a file that is not a PGN is left alone")
    func ignoresOthers() {
        let delegate = AppDelegate(model: Harness.make(populated: false).model)
        delegate.application(NSApplication.shared, open: [URL(string: "app.bedford://oauth")!, URL(fileURLWithPath: "/tmp/notes.txt")])
        #expect(delegate.pendingFile == nil)
    }

    @Test("The bundle's Info.plist claims the PGN type as a viewer, and only a release build carries the update feed")
    func plist() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/build-app.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        let start = try #require(text.range(of: "<?xml"))
        let end = try #require(text.range(of: "</plist>"))
        let template = String(text[start.lowerBound..<end.upperBound]).replacingOccurrences(of: "${version}", with: "0.1.0")
        func parse(_ updates: String) throws -> [String: Any] {
            let xml = template.replacingOccurrences(of: "${updates}", with: updates)
            return try #require(try PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any])
        }
        let plist = try parse("")
        #expect(!Updates.isOn(plist))
        let opening = try #require(text.range(of: "updates=\"<key>"))
        let closing = try #require(text.range(of: "\"\nfi", range: opening.upperBound..<text.endIndex))
        let release = try parse(String(text[text.index(opening.upperBound, offsetBy: -5)..<closing.lowerBound]))
        #expect(Updates.isOn(release))
        #expect(release["SUEnableAutomaticChecks"] as? Bool == true)
        let types = try #require(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(types.first?["LSItemContentTypes"] as? [String] == ["com.apple.chess.pgn"])
        #expect(types.first?["CFBundleTypeRole"] as? String == "Viewer")
        let imported = try #require(plist["UTImportedTypeDeclarations"] as? [[String: Any]])
        let tags = imported.first?["UTTypeTagSpecification"] as? [String: Any]
        #expect(tags?["public.filename-extension"] as? [String] == ["pgn"])
        #expect((plist["CFBundleURLTypes"] as? [[String: Any]])?.count == 1)
    }
}
