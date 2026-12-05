import Testing

@testable import BedfordApp

@MainActor
@Suite("Updates through Sparkle")
struct UpdatesTests {
    @Test("Only a build with both a feed and a public key checks for updates")
    func onlyReleaseBuilds() {
        let release: [String: Any] = ["SUFeedURL": "https://github.com/Chase235/bedford/releases/latest/download/appcast.xml", "SUPublicEDKey": "key"]
        #expect(Updates.isOn(release))
        #expect(!Updates.isOn(nil))
        #expect(!Updates.isOn([:]))
        #expect(!Updates.isOn(["SUFeedURL": "https://example.com/appcast.xml"]))
        #expect(!Updates.isOn(["SUFeedURL": "", "SUPublicEDKey": "key"]))
    }

    @Test("A build made on this Mac starts no updater and adds no menu item")
    func devBuildStaysQuiet() {
        Updates.start(info: [:])
        #expect(Updates.menuItem() == nil)
        #expect(Updates.menuTitle == "Check for Updates…")
    }
}
