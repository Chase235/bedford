import AppKit

/// The four app icons from the icon study (Figma, "bedford · app icon · round 1"), the engraved plate first as the
/// default. The bundle's own icon is the engraved plate; another choice replaces the Dock icon while Bedford runs.
enum AppIconChoice: String, CaseIterable, Sendable {
    case engraved, slate, ink, glass

    static let key = "bedford.appIcon"

    var title: String {
        switch self {
        case .engraved: "Engraved"
        case .slate: "Slate"
        case .ink: "Ink"
        case .glass: "Glass"
        }
    }

    static func stored(_ defaults: UserDefaults? = .standard) -> AppIconChoice {
        defaults?.string(forKey: key).flatMap(AppIconChoice.init(rawValue:)) ?? .engraved
    }

    @MainActor
    func apply() {
        guard self != .engraved, let url = Bundle.module.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons") else {
            NSApp.applicationIconImage = nil
            return
        }
        NSApp.applicationIconImage = NSImage(contentsOf: url)
    }
}
