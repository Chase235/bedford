import AppKit
import Board
import Design
import FairPlay
import Foundation
import Observation
import Telemetry

/// The settings the player keeps that the model does not hold. Sound lives in the model, which toggles it by command.
@MainActor @Observable
final class OverlaySettings {
    var legalMarksShown: Bool { didSet { store(legalMarksShown, "bedford.legalMarks") } }
    var appearancePin: AppearancePin { didSet { store(appearancePin.rawValue, "bedford.appearance") } }
    var checkStyle: CheckStyle { didSet { store(checkStyle.rawValue, "bedford.checkStyle") } }
    var appIcon: AppIconChoice { didSet { store(appIcon.rawValue, AppIconChoice.key) } }
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        legalMarksShown = defaults?.object(forKey: "bedford.legalMarks") as? Bool ?? true
        appearancePin = defaults?.string(forKey: "bedford.appearance").flatMap(AppearancePin.init(rawValue:)) ?? .system
        checkStyle = defaults?.string(forKey: "bedford.checkStyle").flatMap(CheckStyle.init(rawValue:)) ?? .line
        appIcon = AppIconChoice.stored(defaults)
    }

    private func store(_ value: Any, _ key: String) { defaults?.set(value, forKey: key) }

    /// Words for the rule the lock is under, read from the one policy value.
    static func fairPlayLine(_ policy: LockPolicy = LockSettings.policy) -> String {
        switch policy {
        case .absolute: "Fair play: Review and Watch are closed while any game is in progress."
        case .position: "Fair play: Review and Watch are closed for any game that shares a position with one of yours in progress."
        case .lichess: "Fair play: evaluations are closed while any game is in progress."
        }
    }
}

/// Settings: sound, legal marks, the default board theme, notifications, the account with Sign out, and the fair-play rule in force.
final class SettingsCard: OverlayCardView, OverlayCard {
    let model: AppModel
    let settings: OverlaySettings
    private let soundRow: OverlaySegmented
    private let marksRow: OverlaySegmented
    private let appearanceRow = ThemeSwatches(frame: .zero)
    private let checkRow = CheckStylePicker(frame: .zero)
    private let piecesRow: OverlaySegmented
    private let notifyRow: OverlaySegmented
    private let chatRow: OverlaySegmented
    private let badgeRow: OverlaySegmented
    private let menuBarRow: OverlaySegmented
    private let usageRow: OverlaySegmented
    private let iconRow: OverlaySegmented
    private(set) var signOutAsked = false
    /// Set when the host is too short for the full layout: each label moves to the left of its control.
    private(set) var isCompact = false
    /// Set when even that is too tall: the rows stand in two columns.
    private(set) var isWide = false
    private let signOut: OverlayButton
    private let done: OverlayButton
    private var watch: ModelWatch?

    init(model: AppModel, settings: OverlaySettings) {
        self.model = model
        self.settings = settings
        let ink = OverlayInk()
        soundRow = OverlaySegmented(label: "Sound", segments: [Segment("On"), Segment("Off")], selected: 0, ink: ink)
        marksRow = OverlaySegmented(label: "Legal marks", segments: [Segment("Shown"), Segment("Hidden")], selected: 0, ink: ink)
        piecesRow = OverlaySegmented(label: "Pieces", segments: PieceSet.allCases.map { Segment($0.name) }, selected: 0, ink: ink)
        notifyRow = OverlaySegmented(label: "Notifications", segments: [Segment("On"), Segment("Off")], selected: 1, ink: ink)
        chatRow = OverlaySegmented(label: "Chat", segments: [Segment("On"), Segment("Off")], selected: 0, ink: ink)
        badgeRow = OverlaySegmented(label: "Dock badge", segments: [Segment("On"), Segment("Off")], selected: 0, ink: ink)
        menuBarRow = OverlaySegmented(label: "Menu bar icon", segments: [Segment("On"), Segment("Off")], selected: 1, ink: ink)
        usageRow = OverlaySegmented(label: "Share usage with Bedford", segments: [Segment("On"), Segment("Off")], selected: 0, ink: ink)
        iconRow = OverlaySegmented(label: "App icon", segments: AppIconChoice.allCases.map { Segment($0.title) }, selected: 0, ink: ink)
        signOut = OverlayButton(title: "Sign out", style: .outline, ink: ink)
        done = OverlayButton(title: "Done", style: .solid, ink: ink)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Settings")
        for view in [soundRow, marksRow, piecesRow, appearanceRow, checkRow, iconRow, chatRow, badgeRow, menuBarRow, usageRow, signOut, done] { addSubview(view) }
        iconRow.onChange = { [weak self] index in
            let choice = AppIconChoice.allCases[index]
            self?.settings.appIcon = choice
            choice.apply()
            Telemetry.capture(.settingChanged(name: "appIcon", value: choice.rawValue))
            self?.edited()
        }
        addSubview(notifyRow)
        notifyRow.onChange = { [model, weak self] index in
            self?.edited()
            guard (index == 0) != model.notificationsOn else { return }
            Self.report("notifications", index == 0)
            Task { await model.setNotifications(index == 0) }
        }
        chatRow.onChange = { [model, weak self] index in
            self?.edited()
            Self.report("chat", index == 0)
            model.setChat(on: index == 0)
        }
        badgeRow.onChange = { [model, weak self] index in
            self?.edited()
            Self.report("dockBadge", index == 0)
            model.setDockBadge(on: index == 0)
        }
        menuBarRow.onChange = { [model, weak self] index in
            self?.edited()
            Self.report("menuBar", index == 0)
            model.setMenuBar(on: index == 0)
        }
        soundRow.onChange = { [model, weak self] index in
            self?.edited()
            Self.report("sound", index == 0)
            model.setSound(on: index == 0)
        }
        marksRow.onChange = { [weak self] index in
            self?.edited()
            Self.report("legalMarks", index == 0)
            self?.settings.legalMarksShown = index == 0
        }
        piecesRow.onChange = { [model, weak self] index in
            self?.edited()
            Telemetry.capture(.settingChanged(name: "pieceSet", value: PieceSet.allCases[index].rawValue))
            model.setPieceSet(PieceSet.allCases[index])
        }
        checkRow.onChoose = { [weak self] style in
            self?.edited()
            Telemetry.capture(.settingChanged(name: "checkStyle", value: style.rawValue))
            self?.settings.checkStyle = style
        }
        appearanceRow.onChoose = { [model, weak self] theme in
            self?.edited()
            Telemetry.capture(.settingChanged(name: "theme", value: theme.rawValue))
            model.setDefaultBoardTheme(theme)
        }
        usageRow.onChange = { [weak self] index in
            self?.edited()
            Telemetry.setSharing(index == 0)
        }
        signOut.onPress = { [weak self] in self?.pressSignOut() }
        done.onPress = { [weak self] in self?.onClose?() }
        sync()
    }

    private static func report(_ name: String, _ on: Bool) {
        Telemetry.capture(.settingChanged(name: name, value: on ? "on" : "off"))
    }

    var openingFocus: NSView? { soundRow }
    var canSignOut: Bool { signOut.isOn }

    func perform(sound on: Bool) { soundRow.choose(on ? 0 : 1) }
    func perform(chat on: Bool) { chatRow.choose(on ? 0 : 1) }
    func perform(dockBadge on: Bool) { badgeRow.choose(on ? 0 : 1) }
    func perform(menuBar on: Bool) { menuBarRow.choose(on ? 0 : 1) }
    override var tabStops: [NSView] { [soundRow, marksRow, piecesRow, checkRow, appearanceRow, iconRow, notifyRow, badgeRow, menuBarRow, chatRow, usageRow, signOut, done] }

    /// Signing out ends the session and forgets the token, so the first press asks and a second one acts. Any other
    /// change in the card takes the question back.
    func pressSignOut() {
        guard signOut.isOn else { return }
        guard signOutAsked else {
            signOutAsked = true
            refreshAccountLine()
            return
        }
        signOutAsked = false
        Task { [model] in await model.run(.signOut) }
    }

    private func edited() {
        guard signOutAsked else { return }
        signOutAsked = false
        refreshAccountLine()
    }

    private func refreshAccountLine() {
        needsDisplay = true
        if bounds.width > 0 { layOut(width: bounds.width) }
    }

    override func inkDidChange() {
        for row in [soundRow, marksRow, piecesRow, iconRow, chatRow, badgeRow, menuBarRow, usageRow] { row.ink = ink }
        notifyRow.ink = ink
        signOut.ink = ink
        done.ink = ink
    }

    func opened() {
        sync()
        watch = ModelWatch(
            read: { [model, settings] in
                _ = model.soundIsOn
                _ = model.session
                _ = model.notificationsOn
                _ = model.words.chatIsOn
                _ = model.dockBadgeIsOn
                _ = model.menuBarIsOn
                _ = settings.legalMarksShown
                _ = settings.checkStyle
                _ = model.pieceSet
                _ = model.defaultBoardTheme
            },
            onChange: { [weak self] in self?.sync() })
    }

    func close() {
        watch?.stop()
        watch = nil
    }

    var accountLine: String {
        if signOutAsked, signOut.isOn { return "Sign out of Lichess? Press again." }
        if model.isDemo { return "The demo has no account, so there is no sign out." }
        switch model.session {
        case .signedIn(let name): return "Signed in to Lichess as \(name)."
        case .signingIn: return "Signing in."
        case .unreachable: return "Signed in, but Lichess did not answer. Press Cmd-R to try again."
        case .signedOut: return "Signed out. Watch and play on this Mac still work."
        }
    }

    func sync() {
        soundRow.selected = model.soundIsOn ? 0 : 1
        marksRow.selected = settings.legalMarksShown ? 0 : 1
        appearanceRow.theme = model.defaultBoardTheme
        piecesRow.selected = PieceSet.allCases.firstIndex(of: model.pieceSet) ?? 0
        checkRow.style = settings.checkStyle
        checkRow.theme = model.defaultBoardTheme
        checkRow.pieceSet = model.pieceSet
        notifyRow.selected = model.notificationsOn ? 0 : 1
        chatRow.selected = model.words.chatIsOn ? 0 : 1
        badgeRow.selected = model.dockBadgeIsOn ? 0 : 1
        menuBarRow.selected = model.menuBarIsOn ? 0 : 1
        usageRow.selected = Telemetry.sharing() ? 0 : 1
        iconRow.selected = AppIconChoice.allCases.firstIndex(of: settings.appIcon) ?? 0
        signOut.isOn = model.command(.signOut)?.isAvailable == true
        if !signOut.isOn { signOutAsked = false }
        needsDisplay = true
        if bounds.width > 0 { layOut(width: bounds.width) }
    }

    func place(in host: CGSize) {
        var width = max(0, min(OverlayMetrics.formWidth, host.width - 2 * Metrics.inset))
        isCompact = false
        isWide = false
        let room = host.height * (1 - OverlayMetrics.paletteTop) - Metrics.inset
        isCompact = layOut(width: width, measuring: true) > room
        if isCompact, layOut(width: width, measuring: true) > room {
            isWide = true
            width = min(2 * OverlayMetrics.formWidth, host.width - 2 * Metrics.inset)
        }
        let height = layOut(width: width, measuring: true)
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: (host.height * OverlayMetrics.paletteTop).rounded(), width: width,
            height: height)
        layOut(width: width)
    }

    @discardableResult
    private func layOut(width: CGFloat, measuring: Bool = false) -> CGFloat {
        let pad = Metrics.padding
        let columnGap = 3 * pad
        let inner = isWide ? ((width - 2 * pad - columnGap) / 2).rounded(.down) : width - 2 * pad
        var left = pad
        var y = pad
        var items: [DrawnText] = []
        func labelled(_ text: String, _ view: NSView, height: CGFloat = OverlayMetrics.controlHeight) {
            let label = OverlayFonts.lineHeight(OverlayRoles.label)
            if isCompact {
                let column = (inner * 0.44).rounded()
                let compactHeight = min(height, CGFloat(CheckStyle.allCases.count) * CheckStylePicker.rowHeight + 8)
                items.append(
                    DrawnText(
                        text: text, role: OverlayRoles.labelDim,
                        rect: CGRect(x: left, y: y + ((OverlayMetrics.controlHeight - label) / 2).rounded(), width: column - OverlayMetrics.columnGap, height: label)))
                view.frame = CGRect(x: left + column, y: y, width: inner - column, height: height == OverlayMetrics.controlHeight ? height : compactHeight)
                y += view.frame.height + OverlayMetrics.labelGap + 2
                return
            }
            items.append(DrawnText(text: text, role: OverlayRoles.labelDim, rect: CGRect(x: left, y: y, width: inner, height: label)))
            y += label + OverlayMetrics.labelGap
            view.frame = CGRect(x: left, y: y, width: inner, height: height)
            y += height + OverlayMetrics.sectionGap
        }
        func paragraph(_ text: String, role: OverlayRole, color: ColorToken? = nil) {
            let height = ink.wrappedHeight(text, role: role, width: inner)
            items.append(DrawnText(text: text, role: role, rect: CGRect(x: left, y: y, width: inner, height: height), color: color, wraps: true))
            y += height
        }

        items.append(
            DrawnText(text: "Settings", role: OverlayRoles.display, rect: CGRect(x: left, y: y, width: inner, height: OverlayMetrics.paletteHeader)))
        y += OverlayMetrics.paletteHeader + OverlayMetrics.sectionGap
        let top = y
        labelled("Sound", soundRow)
        labelled("Legal marks on the board", marksRow)
        labelled("Pieces", piecesRow)
        labelled("Check and mate indicator", checkRow, height: CheckStylePicker.height)
        labelled("Default board theme", appearanceRow)
        labelled("App icon", iconRow)
        let firstColumn = y
        if isWide {
            left += inner + columnGap
            y = top
        }
        labelled("Notifications when it is your move", notifyRow)
        labelled("Dock badge", badgeRow)
        labelled("Menu bar icon", menuBarRow)
        labelled("Chat with your opponent", chatRow)
        labelled("Share usage with Bedford", usageRow)

        if isCompact { y += OverlayMetrics.labelGap }
        items.append(
            DrawnText(
                text: "Account", role: OverlayRoles.labelDim,
                rect: CGRect(x: left, y: y, width: inner, height: OverlayFonts.lineHeight(OverlayRoles.label))))
        y += OverlayFonts.lineHeight(OverlayRoles.label) + OverlayMetrics.labelGap
        let buttonWidth = (inner - OverlayMetrics.columnGap) / 4
        signOut.frame = CGRect(x: left + inner - buttonWidth, y: y, width: buttonWidth, height: OverlayMetrics.controlHeight)
        items.append(
            DrawnText(
                text: accountLine, role: OverlayRoles.body,
                rect: CGRect(x: left, y: y, width: inner - buttonWidth - OverlayMetrics.columnGap, height: OverlayMetrics.controlHeight)))
        y += OverlayMetrics.controlHeight + OverlayMetrics.sectionGap

        paragraph(OverlaySettings.fairPlayLine(model.services.lockPolicy), role: OverlayRoles.body)
        y += OverlayMetrics.sectionGap

        done.frame = CGRect(x: left + inner - buttonWidth, y: y, width: buttonWidth, height: OverlayMetrics.controlHeight)
        items.append(
            DrawnText(
                text: "Escape closes.", role: OverlayRoles.label,
                rect: CGRect(x: left, y: y, width: inner - buttonWidth, height: OverlayMetrics.controlHeight)))
        y += OverlayMetrics.controlHeight + pad
        if !measuring { drawn = items }
        return isWide ? max(y, firstColumn + pad) : y
    }
}
