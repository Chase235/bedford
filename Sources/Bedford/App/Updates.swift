import AppKit
import Sparkle

/// Sparkle, in release builds only. A build without a feed and a key in its Info.plist never checks, so a build made
/// on this Mac is never replaced by a public one. Spec: state/2026-12-05-updates-design.md.
@MainActor
enum Updates {
    static let menuTitle = "Check for Updates…"
    private static var controller: SPUStandardUpdaterController?

    /// A test's stand-in for the updater.
    static var checkOverride: (@MainActor () -> Void)?

    /// Checks for an update now, in a build that carries the updater; nil in a build made on this Mac.
    static var check: (@MainActor () -> Void)? {
        if let checkOverride { return checkOverride }
        guard let controller else { return nil }
        return { controller.checkForUpdates(nil) }
    }

    static func isOn(_ info: [String: Any]?) -> Bool {
        guard let feed = info?["SUFeedURL"] as? String, !feed.isEmpty,
              let key = info?["SUPublicEDKey"] as? String, !key.isEmpty else { return false }
        return true
    }

    static func start(info: [String: Any]? = Bundle.main.infoDictionary) {
        guard controller == nil, isOn(info) else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// The app menu's item, or nil in a build that does not update.
    static func menuItem() -> NSMenuItem? {
        guard let controller else { return nil }
        let item = NSMenuItem(title: menuTitle, action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = controller
        return item
    }
}
