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
    let themePicker = TilePicker.boardThemes()
    private let checkRow = CheckStylePicker(frame: .zero)
    private let piecesRow: OverlaySegmented
    private let notifyRow: OverlaySegmented
    private let chatRow: OverlaySegmented
    private let badgeRow: OverlaySegmented
    private let menuBarRow: OverlaySegmented
    private let usageRow: OverlaySegmented
    let iconPicker = TilePicker.appIcons()
    /// Shown in a release build, which carries the updater.
    let updatesButton: OverlayButton
    private(set) var signOutAsked = false
    /// The rows between the title and Done, which scroll when the window is too short for them.
    private let scroll = NSScrollView()
    private let body = SettingsBody()
    /// Softens the body's top or bottom edge while more of it lies beyond that edge.
    private let fade = CAGradientLayer()
    private(set) var fadedEdges = (top: false, bottom: false)
    static let fadeHeight: CGFloat = 24
    private let signOut: OverlayButton
    private let done: OverlayButton
    private var watch: ModelWatch?
    private var scrollObserver: (any NSObjectProtocol)?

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
        updatesButton = OverlayButton(title: Updates.menuTitle, style: .outline, ink: ink)
        signOut = OverlayButton(title: "Sign out", style: .outline, ink: ink)
        done = OverlayButton(title: "Done", style: .solid, ink: ink)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Settings")
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = body
        scroll.wantsLayer = true
        scroll.layer?.mask = fade
        scroll.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.placeFades() } }
        addSubview(scroll)
        addSubview(done)
        for view in [soundRow, marksRow, piecesRow, themePicker, checkRow, iconPicker, chatRow, badgeRow, menuBarRow, usageRow, updatesButton, signOut] {
            body.addSubview(view)
        }
        updatesButton.onPress = { Updates.check?() }
        iconPicker.onChoose = { [weak self] index in
            let choice = AppIconChoice.allCases[index]
            self?.settings.appIcon = choice
            choice.apply()
            Telemetry.capture(.settingChanged(name: "appIcon", value: choice.rawValue))
            self?.edited()
        }
        body.addSubview(notifyRow)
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
        themePicker.onChoose = { [model, weak self] index in
            let theme = BoardTheme.allCases[index]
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
    override var tabStops: [NSView] {
        [soundRow, marksRow, piecesRow, checkRow, themePicker, iconPicker, notifyRow, badgeRow, menuBarRow, chatRow, usageRow]
            + (updatesButton.isHidden ? [] : [updatesButton]) + [signOut, done]
    }

    var doneButton: OverlayButton { done }

    /// Every word the card draws, the title and the foot first, then the body's.
    var allDrawn: [DrawnText] { drawn + body.plate.items }

    /// The body's visible part, in the body's coordinates.
    var visibleBody: CGRect { scroll.documentVisibleRect }
    var bodyScrolls: Bool { body.frame.height > scroll.contentSize.height + 0.5 }

    /// Scrolls the body so a control in it shows, with a little room around it.
    func reveal(_ view: NSView) {
        guard view.superview === body else { return }
        body.scrollToVisible(view.frame.insetBy(dx: 0, dy: -OverlayMetrics.labelGap))
        placeFades()
    }

    private func placeFades() {
        let visible = scroll.documentVisibleRect
        let top = visible.minY > 0.5
        let bottom = visible.maxY < body.frame.height - 0.5
        fadedEdges = (top, bottom)
        let height = max(1, scroll.bounds.height)
        let share = Double(min(Self.fadeHeight / height, 0.5))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = scroll.bounds
        fade.colors = [top ? CGColor(gray: 0, alpha: 0) : CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1),
                       CGColor(gray: 0, alpha: 1), bottom ? CGColor(gray: 0, alpha: 0) : CGColor(gray: 0, alpha: 1)]
        fade.locations = [0, NSNumber(value: share), NSNumber(value: 1 - share), 1]
        // The scroll view is flipped, so the gradient's first stop sits at the top.
        fade.startPoint = CGPoint(x: 0.5, y: scroll.isFlipped ? 0 : 1)
        fade.endPoint = CGPoint(x: 0.5, y: scroll.isFlipped ? 1 : 0)
        CATransaction.commit()
    }

    override func moveFocus(by delta: Int) {
        super.moveFocus(by: delta)
        if let focused = window?.firstResponder as? NSView { reveal(focused) }
    }

    var versionLine: String {
        "Bedford " + ((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "")
    }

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
        if bounds.width > 0 { layOutBody(width: bounds.width) }
    }

    override func inkDidChange() {
        for row in [soundRow, marksRow, piecesRow, chatRow, badgeRow, menuBarRow, usageRow] { row.ink = ink }
        themePicker.ink = ink
        iconPicker.ink = ink
        updatesButton.ink = ink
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
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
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
        themePicker.selected = BoardTheme.allCases.firstIndex(of: model.defaultBoardTheme) ?? 0
        piecesRow.selected = PieceSet.allCases.firstIndex(of: model.pieceSet) ?? 0
        checkRow.style = settings.checkStyle
        checkRow.theme = model.defaultBoardTheme
        checkRow.pieceSet = model.pieceSet
        notifyRow.selected = model.notificationsOn ? 0 : 1
        chatRow.selected = model.words.chatIsOn ? 0 : 1
        badgeRow.selected = model.dockBadgeIsOn ? 0 : 1
        menuBarRow.selected = model.menuBarIsOn ? 0 : 1
        usageRow.selected = Telemetry.sharing() ? 0 : 1
        iconPicker.selected = AppIconChoice.allCases.firstIndex(of: settings.appIcon) ?? 0
        updatesButton.isHidden = Updates.check == nil
        signOut.isOn = model.command(.signOut)?.isAvailable == true
        if !signOut.isOn { signOutAsked = false }
        needsDisplay = true
        if bounds.width > 0 { layOutBody(width: bounds.width) }
    }

    static var headerHeight: CGFloat { Metrics.padding + OverlayMetrics.paletteHeader + OverlayMetrics.sectionGap }
    static var footerHeight: CGFloat { OverlayMetrics.sectionGap + OverlayMetrics.controlHeight + Metrics.padding }

    /// One column. The title and Done stay put; the rows between them scroll when the host is too short for them.
    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.formWidth, host.width - 2 * Metrics.inset))
        let bodyHeight = layOutBody(width: width)
        let room = host.height * (1 - OverlayMetrics.paletteTop) - Metrics.inset
        let height = min(Self.headerHeight + bodyHeight + Self.footerHeight, room).rounded(.down)
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: (host.height * OverlayMetrics.paletteTop).rounded(), width: width,
            height: height)
        let pad = Metrics.padding
        let inner = width - 2 * pad
        let buttonWidth = (inner - OverlayMetrics.columnGap) / 4
        scroll.frame = CGRect(x: 0, y: Self.headerHeight, width: width, height: max(0, height - Self.headerHeight - Self.footerHeight))
        body.frame = CGRect(x: 0, y: 0, width: width, height: bodyHeight)
        scroll.layoutSubtreeIfNeeded()
        placeFades()
        let footer = height - pad - OverlayMetrics.controlHeight
        done.frame = CGRect(x: pad + inner - buttonWidth, y: footer, width: buttonWidth, height: OverlayMetrics.controlHeight)
        drawn = [
            DrawnText(text: "Settings", role: OverlayRoles.display, rect: CGRect(x: pad, y: pad, width: inner, height: OverlayMetrics.paletteHeader)),
            DrawnText(
                text: "Escape closes.", role: OverlayRoles.label,
                rect: CGRect(x: pad, y: footer, width: inner - buttonWidth, height: OverlayMetrics.controlHeight)),
        ]
    }

    /// Lays out the rows in the body and returns its height.
    @discardableResult
    private func layOutBody(width: CGFloat) -> CGFloat {
        let pad = Metrics.padding
        let inner = width - 2 * pad
        var y: CGFloat = 0
        var items: [DrawnText] = []
        let label = OverlayFonts.lineHeight(OverlayRoles.label)
        func labelled(_ text: String, _ view: NSView, height: CGFloat = OverlayMetrics.controlHeight) {
            items.append(DrawnText(text: text, role: OverlayRoles.labelDim, rect: CGRect(x: pad, y: y, width: inner, height: label)))
            y += label + OverlayMetrics.labelGap
            view.frame = CGRect(x: pad, y: y, width: inner, height: height)
            y += height + OverlayMetrics.sectionGap
        }
        func line(_ heading: String, _ text: String, button: OverlayButton, buttonWidth: CGFloat) {
            items.append(DrawnText(text: heading, role: OverlayRoles.labelDim, rect: CGRect(x: pad, y: y, width: inner, height: label)))
            y += label + OverlayMetrics.labelGap
            button.frame = CGRect(x: pad + inner - buttonWidth, y: y, width: buttonWidth, height: OverlayMetrics.controlHeight)
            items.append(
                DrawnText(
                    text: text, role: OverlayRoles.body,
                    rect: CGRect(x: pad, y: y, width: inner - buttonWidth - OverlayMetrics.columnGap, height: OverlayMetrics.controlHeight)))
            y += OverlayMetrics.controlHeight + OverlayMetrics.sectionGap
        }
        labelled("Sound", soundRow)
        labelled("Legal marks on the board", marksRow)
        labelled("Pieces", piecesRow)
        labelled("Check and mate indicator", checkRow, height: CheckStylePicker.height)
        labelled("Default board theme", themePicker, height: TilePicker.height(picture: themePicker.pictureSize))
        labelled("App icon", iconPicker, height: TilePicker.height(picture: iconPicker.pictureSize))
        labelled("Notifications when it is your move", notifyRow)
        labelled("Dock badge", badgeRow)
        labelled("Menu bar icon", menuBarRow)
        labelled("Chat with your opponent", chatRow)
        labelled("Share usage with Bedford", usageRow)
        if !updatesButton.isHidden {
            line("Updates", versionLine, button: updatesButton, buttonWidth: (inner * 0.42).rounded())
        }
        line("Account", accountLine, button: signOut, buttonWidth: (inner - OverlayMetrics.columnGap) / 4)
        let fairPlay = OverlaySettings.fairPlayLine(model.services.lockPolicy)
        let fairHeight = ink.wrappedHeight(fairPlay, role: OverlayRoles.body, width: inner)
        items.append(DrawnText(text: fairPlay, role: OverlayRoles.body, rect: CGRect(x: pad, y: y, width: inner, height: fairHeight), wraps: true))
        y += fairHeight + OverlayMetrics.sectionGap
        body.plate.items = items
        body.plate.ink = ink
        if body.frame.width == width { body.frame.size.height = y }
        return y
    }
}

/// The part of Settings that scrolls: the rows and their words.
final class SettingsBody: NSView {
    let plate = OverlayTextPlate(frame: .zero)

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(plate)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        plate.frame = bounds
    }
}
