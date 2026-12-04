import AppKit
import Foundation
import UniformTypeIdentifiers

/// Asks the player for one file. Tests replace it so no panel is ever shown.
public protocol FileChooser: Sendable {
    /// The chosen file, or nil when the player cancelled.
    func chooseFile() async -> URL?
}

/// Used where no panel can be shown.
public struct NoFileChooser: FileChooser {
    public init() {}
    public func chooseFile() async -> URL? { nil }
}

/// The system open panel, as a sheet on the window when there is one.
@MainActor
public final class PanelFileChooser: FileChooser {
    private let anchor: @MainActor () -> NSWindow?

    public init(anchor: @escaping @MainActor () -> NSWindow?) {
        self.anchor = anchor
    }

    public nonisolated func chooseFile() async -> URL? { await show() }

    private func show() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = "Choose a PGN file to step through in Review."
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText]
        return await withCheckedContinuation { continuation in
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
            if let window = anchor() {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }
    }
}
