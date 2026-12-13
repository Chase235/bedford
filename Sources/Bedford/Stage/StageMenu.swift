import AppKit

/// The main menu: the standard Application, Edit, View, Game and Window menus, with every Bedford item read from the
/// model's command table, so a title, a key and an availability are written once.
@MainActor
public final class StageMenu: NSObject, NSMenuItemValidation, NSMenuDelegate {
    public let menu = NSMenu()
    private weak var stage: StageView?
    private var items: [CommandID: NSMenuItem] = [:]
    private let openGames = NSMenu(title: "Open game")
    private let windowMenu = NSMenu(title: "Window")
    private let servicesMenu = NSMenu(title: "Services")
    private let helpMenu = NSMenu(title: "Help")

    public init(stage: StageView) {
        self.stage = stage
        super.init()
        build()
    }

    public func install() {
        NSApp.mainMenu = menu
        NSApp.windowsMenu = windowMenu
        NSApp.servicesMenu = servicesMenu
        NSApp.helpMenu = helpMenu
    }

    // MARK: Building

    private var model: AppModel? { stage?.model }

    private func build() {
        menu.addItem(submenuItem("Bedford", applicationMenu()))
        menu.addItem(submenuItem("File", fileMenu()))
        menu.addItem(submenuItem("Edit", editMenu()))
        menu.addItem(submenuItem("View", viewMenu()))
        menu.addItem(submenuItem("Game", gameMenu()))
        menu.addItem(submenuItem("Window", windowMenuItems()))
        menu.addItem(submenuItem("Help", helpMenu))
    }

    private func submenuItem(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        submenu.title = title
        submenu.delegate = self
        item.submenu = submenu
        return item
    }

    private func applicationMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "About Bedford", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        if let updates = Updates.menuItem() { m.addItem(updates) }
        m.addItem(.separator())
        m.addItem(commandItem(.settings, title: "Settings\u{2026}"))
        m.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = servicesMenu
        m.addItem(services)
        m.addItem(.separator())
        m.addItem(withTitle: "Hide Bedford", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = m.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        m.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Bedford", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return m
    }

    private func fileMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(commandItem(.openFile, title: "Open a PGN file\u{2026}"))
        m.addItem(commandItem(.findGame, title: "Find a game\u{2026}"))
        m.addItem(withTitle: "Close window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return m
    }

    private func editMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = m.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        m.addItem(.separator())
        m.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        m.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        m.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        m.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        m.addItem(.separator())
        for id in [CommandID.copyPGN, .copyFEN, .copyGame] { m.addItem(commandItem(id)) }
        return m
    }

    private func viewMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(commandItem(.focus))
        m.addItem(commandItem(.toggleRail))
        m.addItem(commandItem(.toggleRecord))
        m.addItem(commandItem(.flipBoard))
        m.addItem(commandItem(.nextBoardTheme))
        m.addItem(.separator())
        m.addItem(commandItem(.openOverview))
        m.addItem(commandItem(.nextView))
        m.addItem(commandItem(.previousView))
        for id in [CommandID.showGames, .showPuzzles, .showJourneys, .showWatch] { m.addItem(commandItem(id)) }
        m.addItem(commandItem(.journeysLevel))
        m.addItem(commandItem(.palette))
        m.addItem(commandItem(.toggleSound))
        m.addItem(.separator())
        let full = m.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        return m
    }

    private func gameMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(commandItem(.newGame))
        m.addItem(commandItem(.readList))
        m.addItem(.separator())
        m.addItem(commandItem(.nextGame))
        m.addItem(commandItem(.previousGame))
        let open = NSMenuItem(title: "Open game", action: nil, keyEquivalent: "")
        for id in Self.rowCommands { openGames.addItem(commandItem(id)) }
        open.submenu = openGames
        m.addItem(open)
        m.addItem(.separator())
        for id in [CommandID.stepBack, .stepForward, .stepToStart, .stepToEnd, .playPause, .evaluate, .stopEvaluation, .analyseGame, .nextMarked, .previousMarked] { m.addItem(commandItem(id)) }
        m.addItem(.separator())
        for id in [CommandID.sendMove, .takeBackMove, .tryLine, .offerDraw, .askTakeback, .resign, .abort] { m.addItem(commandItem(id)) }
        m.addItem(.separator())
        for id in [CommandID.nextPuzzle, .puzzleAnswer] { m.addItem(commandItem(id)) }
        m.addItem(.separator())
        for id in [CommandID.claimWin, .claimDraw, .chat, .gameNote] { m.addItem(commandItem(id)) }
        m.addItem(.separator())
        m.addItem(commandItem(.aboutOpponent))
        m.addItem(.separator())
        for id in [CommandID.findFamousGame, .keepGame] { m.addItem(commandItem(id)) }
        m.addItem(.separator())
        m.addItem(commandItem(.signIn))
        m.addItem(commandItem(.signOut))
        return m
    }

    private func windowMenuItems() -> NSMenu {
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return windowMenu
    }

    static let rowCommands: [CommandID] = [
        .openRow1, .openRow2, .openRow3, .openRow4, .openRow5, .openRow6, .openRow7, .openRow8, .openRow9,
    ]

    private func commandItem(_ id: CommandID, title: String? = nil) -> NSMenuItem {
        let command = model?.command(id)
        let item = NSMenuItem(title: title ?? command?.title ?? id.rawValue, action: #selector(runCommand(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = id.rawValue
        if let shortcut = command?.shortcut { Self.apply(shortcut, to: item) }
        items[id] = item
        return item
    }

    // MARK: Keys

    /// A shortcut as AppKit writes it: a character and a modifier mask.
    public static func apply(_ shortcut: Shortcut, to item: NSMenuItem) {
        item.keyEquivalent = keyEquivalent(for: shortcut.key)
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers.contains(.command) { mask.insert(.command) }
        if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
        if shortcut.modifiers.contains(.option) { mask.insert(.option) }
        if shortcut.modifiers.contains(.control) { mask.insert(.control) }
        item.keyEquivalentModifierMask = mask
    }

    public static func keyEquivalent(for key: String) -> String {
        switch key {
        case "return": "\r"
        case "escape": "\u{1B}"
        case "space": " "
        case "left": String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case "right": String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case "up": String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case "down": String(UnicodeScalar(NSDownArrowFunctionKey)!)
        default: key
        }
    }

    // MARK: Running and validating

    @objc private func runCommand(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = CommandID(rawValue: raw), let stage else { return }
        Task { await stage.run(id) }
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let raw = item.representedObject as? String, let id = CommandID(rawValue: raw) else { return true }
        return stage?.canRun(id) ?? false
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        refreshTitles()
    }

    /// Titles that depend on the state: the rail, the record, the sound, and which game a number opens.
    public func refreshTitles() {
        guard let model else { return }
        for (id, item) in items {
            if let title = model.command(id)?.title { item.title = title }
        }
        items[.focus]?.title = model.focusIsOn ? "Leave focus" : "Focus Mode"
        items[.toggleRail]?.title = model.railIsHidden ? "Show the sidebar" : "Hide the sidebar"
        items[.toggleRecord]?.title = model.recordIsHidden ? "Show Moves" : "Hide Moves"
        items[.toggleSound]?.title = model.soundIsOn ? "Sound off" : "Sound on"
        for id in [CommandID.copyPGN, .copyFEN] { items[id]?.toolTip = model.copyRefusal }
        for id in AppModel.lockClosedCommands { items[id]?.toolTip = model.lockClosedWords(id) }
        let rows = model.shortcutRows
        for (index, id) in Self.rowCommands.enumerated() {
            guard let item = items[id] else { continue }
            item.title = index < rows.count ? "\(index + 1)  \(rows[index].opponent)" : "Open game \(index + 1)"
        }
    }

    public func item(for id: CommandID) -> NSMenuItem? { items[id] }
}
