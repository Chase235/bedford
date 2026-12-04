import AppKit
import Design

/// The one window, built as pli builds its own: full-size content, a hidden title, a transparent title bar, full screen
/// as a primary behaviour, and the field in the `bg` token in whichever palette the system is in. It also tells the
/// model when it is visible, key or full screen.
@MainActor
public final class StageWindow: NSObject, NSWindowDelegate {
    public let window: NSWindow
    public let stage: StageView
    public let menu: StageMenu
    private let model: AppModel

    public init(model: AppModel, size: CGSize = CGSize(width: 1512, height: 944)) {
        self.model = model
        stage = StageView(
            model: model, frame: CGRect(origin: .zero, size: size),
            settings: OverlaySettings(defaults: model.isDemo ? nil : .standard))
        menu = StageMenu(stage: stage)
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = model.isDemo ? "Bedford demo" : "Bedford"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = StageLayout.minimumContentSize
        window.contentView = stage
        window.delegate = self
        window.isReleasedWhenClosed = false
        stage.autoresizingMask = [.width, .height]
        window.backgroundColor = stage.backgroundColor
        window.appearance = NSAppearance(named: .darkAqua)
    }

    public func show() {
        let name = model.isDemo ? "BedfordDemo" : "BedfordMain"
        let restored = Self.hasSavedFrame(named: name)
        window.setFrameAutosaveName(name)
        if !restored { window.center() }
        window.makeKeyAndOrderFront(nil)
        menu.install()
        model.setWindowVisible(window.occlusionState.contains(.visible))
    }

    /// The Bool that `setFrameAutosaveName` returns says only whether the name was free, so the saved frame is read where
    /// AppKit keeps it.
    static func hasSavedFrame(named name: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: "NSWindow Frame \(name)") != nil
    }

    // MARK: NSWindowDelegate

    public func windowDidBecomeKey(_ notification: Notification) {
        Task { await model.windowDidBecomeKey() }
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        model.setWindowVisible(window.occlusionState.contains(.visible))
    }

    public func windowDidMiniaturize(_ notification: Notification) { model.setWindowVisible(false) }

    public func windowDidDeminiaturize(_ notification: Notification) {
        model.setWindowVisible(window.occlusionState.contains(.visible))
    }

    public func windowDidEnterFullScreen(_ notification: Notification) { model.setFullScreen(true) }
    public func windowDidExitFullScreen(_ notification: Notification) { model.setFullScreen(false) }

    public func windowWillClose(_ notification: Notification) {
        model.setWindowVisible(false)
        stage.boardView.shutdownSound()
    }
}
