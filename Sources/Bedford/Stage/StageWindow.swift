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
    private var focusWatch: ModelWatch?
    /// Focus put the window in full screen, so leaving focus takes it out.
    private var focusTookScreen = false
    private var isChangingScreen = false
    private var changeBegan = false
    var isFull: () -> Bool = { false }
    var toggleFull: () -> Void = {}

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
        isFull = { [weak window] in window?.styleMask.contains(.fullScreen) == true }
        toggleFull = { [weak window] in window?.toggleFullScreen(nil) }
        focusWatch = ModelWatch(read: { [weak model] in _ = model?.focusIsOn }, onChange: { [weak self] in self?.followFocus() })
    }

    /// Takes the window full screen for focus, and gives it back as it was. AppKit ignores a change asked for during
    /// another, so one asked for then waits for the change to land.
    func followFocus() {
        guard !isChangingScreen else { return }
        if model.focusIsOn, !isFull() {
            focusTookScreen = true
            changeScreen()
        } else if !model.focusIsOn, isFull(), focusTookScreen {
            changeScreen()
        } else if !model.focusIsOn, !isFull() {
            focusTookScreen = false
        }
    }

    /// Asks once and waits for the change. AppKit can drop a request without a word, and then leaving is asked for again.
    private func changeScreen() {
        isChangingScreen = true
        changeBegan = false
        toggleFull()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, isChangingScreen, !changeBegan else { return }
            isChangingScreen = false
            if !model.focusIsOn { followFocus() }
        }
    }

    /// AppKit can drop a change asked for inside its own callback, so it is asked for on the next turn.
    private func followFocusNext() {
        Task { @MainActor [weak self] in self?.followFocus() }
    }

    public func show() {
        let name = model.isDemo ? "BedfordDemo" : "BedfordMain"
        let restored = Self.hasSavedFrame(named: name)
        window.setFrameAutosaveName(name)
        if !restored { window.center() }
        window.makeKeyAndOrderFront(nil)
        menu.install()
        setVisible(window.occlusionState.contains(.visible))
    }

    /// The Bool that `setFrameAutosaveName` returns says only whether the name was free, so the saved frame is read where
    /// AppKit keeps it.
    static func hasSavedFrame(named name: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: "NSWindow Frame \(name)") != nil
    }

    private func setVisible(_ visible: Bool) {
        model.setWindowVisible(visible)
        stage.windowShows = visible
    }

    // MARK: NSWindowDelegate

    public func windowDidBecomeKey(_ notification: Notification) {
        Task { await model.windowDidBecomeKey() }
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        setVisible(window.occlusionState.contains(.visible))
    }

    public func windowDidMiniaturize(_ notification: Notification) { setVisible(false) }

    public func windowDidDeminiaturize(_ notification: Notification) {
        setVisible(window.occlusionState.contains(.visible))
    }

    public func windowWillEnterFullScreen(_ notification: Notification) {
        isChangingScreen = true
        changeBegan = true
    }

    public func windowDidEnterFullScreen(_ notification: Notification) {
        isChangingScreen = false
        model.setFullScreen(true)
        followFocusNext()
    }

    /// The player left full screen by hand, which ends focus. Leaving focus ended it already.
    public func windowWillExitFullScreen(_ notification: Notification) {
        isChangingScreen = true
        changeBegan = true
        focusTookScreen = false
        model.leaveFocus()
    }

    public func windowDidExitFullScreen(_ notification: Notification) {
        isChangingScreen = false
        model.setFullScreen(false)
        followFocusNext()
    }

    public func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        isChangingScreen = false
        focusTookScreen = false
    }

    public func windowDidFailToExitFullScreen(_ window: NSWindow) { isChangingScreen = false }

    public func windowWillClose(_ notification: Notification) {
        model.setWindowVisible(false)
        stage.boardView.shutdownSound()
    }
}
