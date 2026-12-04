import AppKit

/// Keeps the Dock badge on the list's count.
@MainActor
final class BadgeFollower {
    private let model: AppModel
    private let set: @MainActor (String?) -> Void
    private var shown: String?
    private var watch: ModelWatch?

    init(model: AppModel, set: @escaping @MainActor (String?) -> Void) {
        self.model = model
        self.set = set
        watch = ModelWatch(read: { _ = model.gamesNeedingMove; _ = model.dockBadgeIsOn }, onChange: { [weak self] in self?.update() })
        update()
    }

    func update() {
        let label = model.dockBadgeIsOn ? BadgePlan.label(needingMove: model.gamesNeedingMove) : nil
        guard label != shown else { return }
        shown = label
        set(label)
    }

    /// A badge left on the Dock after quit would be a number nobody updates.
    func clear() {
        watch?.stop()
        shown = nil
        set(nil)
    }
}

/// What Bedford is while its window is closed: a Dock icon with a count, notices, and a window that comes back.
@MainActor
final class AppPresence {
    private let model: AppModel
    private let shell: StageWindow
    private let badge: BadgeFollower
    private let notifier: SystemNotifier?
    private var menuBar: MenuBarItem?
    private var isReady = false
    private var waitingTarget: String?

    init(model: AppModel, shell: StageWindow) {
        self.model = model
        self.shell = shell
        badge = BadgeFollower(model: model) { NSApp.dockTile.badgeLabel = $0 }
        notifier = model.isDemo ? nil : SystemNotifier.make()
        model.installNotifier(notifier) { [weak model] in NSApp.isActive && model?.windowIsVisible == true }
        notifier?.onOpen = { [weak self] in self?.open($0) }
        menuBar = MenuBarItem(model: model, open: { [weak self] in self?.open($0) }, show: { [weak self] in self?.bringForward() })
        menuBar?.follow()
    }

    func showWindow() {
        guard !shell.window.isVisible, !shell.window.isMiniaturized else { return }
        shell.window.makeKeyAndOrderFront(nil)
    }

    /// The account and the list are read. A notice clicked before that waits until now, because nothing opens unread.
    func sessionStarted() {
        isReady = true
        if let target = waitingTarget { open(target) }
    }

    func clearBadge() { badge.clear() }

    private func bringForward() {
        if shell.window.isMiniaturized { shell.window.deminiaturize(nil) }
        showWindow()
        NSApp.activate()
    }

    private func open(_ target: String) {
        guard isReady else {
            waitingTarget = target
            return
        }
        waitingTarget = nil
        bringForward()
        Task { await model.openAnnounced(target) }
    }
}
