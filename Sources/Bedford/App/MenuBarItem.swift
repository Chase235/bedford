import AppKit
import Board
import Design

/// A menu item that runs a closure.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let work: @MainActor () -> Void

    init(_ title: String, _ work: @escaping @MainActor () -> Void) {
        self.work = work
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc func run() { work() }
}

/// Bedford in the menu bar: a knight, the count of games waiting for your move, and a menu that opens them. Settings
/// turns it on.
@MainActor
final class MenuBarItem: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let model: AppModel
    private let open: @MainActor (String) -> Void
    private let show: @MainActor () -> Void
    private var item: NSStatusItem?
    private var watch: ModelWatch?
    private var isOpen = false

    init(model: AppModel, open: @escaping @MainActor (String) -> Void, show: @escaping @MainActor () -> Void) {
        self.model = model
        self.open = open
        self.show = show
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Puts the icon in the menu bar while the setting is on, and keeps its count.
    func follow() {
        watch = ModelWatch(
            read: { [model] in _ = model.menuBarIsOn; _ = model.gamesNeedingMove }, onChange: { [weak self] in self?.update() })
        update()
    }

    private func update() {
        guard model.menuBarIsOn else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil {
            let made = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            made.menu = menu
            made.button?.image = Self.icon
            made.button?.imagePosition = .imageLeading
            item = made
        }
        let waiting = model.gamesNeedingMove
        item?.button?.title = Self.count(waiting)
        item?.button?.setAccessibilityLabel(waiting == 0 ? "Bedford" : "Bedford, \(waiting) waiting for your move")
    }

    static func count(_ waiting: Int) -> String { waiting == 0 ? "" : " \(waiting)" }

    /// The set's knight as a template, so the menu bar colors it.
    static let icon: NSImage = {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side))
        for scale in [1.0, 2.0] {
            let drawn = PieceLab.silhouette(.knight, color: SRGB(hex: 0x000000), points: Double(side), scale: scale)
            let rep = NSBitmapImageRep(cgImage: drawn)
            rep.size = image.size
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        return image
    }()

    // MARK: The menu

    func menuNeedsUpdate(_ menu: NSMenu) { fill() }

    /// The list can be minutes old while the window is closed, so opening the menu reads it again.
    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        Task { [weak self] in
            await self?.model.windowDidBecomeKey()
            if self?.isOpen == true { self?.fill() }
        }
    }

    func menuDidClose(_ menu: NSMenu) { isOpen = false }

    private func fill() {
        menu.removeAllItems()
        let now = model.clock.now()
        if model.isSignedIn {
            let waiting = model.rows.filter(\.needsMove)
            if waiting.isEmpty {
                let none = NSMenuItem(title: "No games waiting for your move", action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
            } else {
                menu.addItem(.sectionHeader(title: "Your move"))
                for row in waiting {
                    let game = ActionMenuItem(row.opponent) { [weak self] in self?.open(row.id) }
                    game.badge = row.timeLeft(at: now).map { NSMenuItemBadge(string: $0) }
                    menu.addItem(game)
                }
            }
            let challenges = model.rows.filter(\.canAnswer)
            if !challenges.isEmpty { menu.addItem(.sectionHeader(title: "Challenges")) }
            for row in challenges { menu.addItem(challenge(row)) }
        } else {
            menu.addItem(ActionMenuItem("Sign in to see your games", show))
        }
        menu.addItem(.separator())
        menu.addItem(command(.newGame))
        menu.addItem(command(.nextPuzzle))
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Open Bedford", show))
        menu.addItem(ActionMenuItem("Quit Bedford") { NSApp.terminate(nil) })
    }

    private func challenge(_ row: GameRow) -> NSMenuItem {
        let item = NSMenuItem(title: row.opponent, action: nil, keyEquivalent: "")
        item.subtitle = row.words
        let answers = NSMenu()
        answers.addItem(ActionMenuItem("Accept") { [model] in Task { await model.acceptChallenge(id: row.id) } })
        answers.addItem(ActionMenuItem("Decline") { [model] in Task { await model.declineChallenge(id: row.id) } })
        item.submenu = answers
        return item
    }

    private func command(_ id: CommandID) -> NSMenuItem {
        ActionMenuItem(id.title) { [weak self] in
            guard let self else { return }
            show()
            Task { [model] in await model.run(id) }
        }
    }
}
