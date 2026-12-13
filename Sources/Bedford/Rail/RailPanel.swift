import AppKit
import Design
import Observation
import QuartzCore

/// The rail: a card at rest elevation that holds New game, the view switch, the list of games in groups, Moves while a
/// game is open, the account line and the plate.
/// It is built as pli's sidebar is, to the same sizes, and it reads the model and nothing else.
///
/// The view lays itself out in whatever rectangle it is given (`place(in:)`), draws offscreen with no window of its
/// own (`still(size:scale:appearance:)`), and runs nothing at rest: no timer, no loop, and a layer changes only when the
/// model or the pointer does.
@MainActor
public final class RailPanel: NSView {
    let model: AppModel
    let now: () -> ContinuousClock.Instant
    /// Opens a game Bedford cannot play in the browser. A test replaces it.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// The last action a click or a key started, so a test can wait for it.
    private(set) var pending: Task<Void, Never>?

    /// Pins the palette, for a still. Without it the view follows the system.
    public var appearanceOverride: Design.Appearance? {
        didSet { if appearanceOverride != oldValue { apply() } }
    }

    /// Pins the backing scale, for a still.
    public var scaleOverride: CGFloat? {
        didSet { if scaleOverride != oldValue { apply() } }
    }

    private(set) var content: RailContent
    private(set) var geometry: RailGeometry
    private(set) var scroll: CGFloat = 0
    private(set) var hovered: RailTarget?
    private(set) var focused: String?
    /// The challenge row a first Return has armed. A second Return accepts it.
    private(set) var armed: String?
    var movesTip: (tag: NSView.ToolTipTag, rect: CGRect)?
    var hasKeyboardFocus = false { didSet { if hasKeyboardFocus != oldValue { apply() } } }
    private var allowsFocus = false
    private var pressed: RailTarget?
    private var keyObserver: (any NSObjectProtocol)?

    private let card = RestCard()
    private let newGameLayer = ActionRowLayer()
    private let switchOutline = QuietLayer()
    private let currentSegment = QuietLayer()
    private let gamesTitle = TextLayer()
    private let watchTitle = TextLayer()
    private let puzzlesTitle = TextLayer()
    private let journeysTitle = TextLayer()
    private let routeIcons = [IconLayer(), IconLayer(), IconLayer(), IconLayer()]
    private let gamesCount = TextLayer()
    private let watchClosedMark = TextLayer()
    private let routesRule = QuietLayer()
    private let hoverPlate = QuietLayer()
    private var hoverPlateRect: CGRect?
    private var hoverLeave = 0
    private let activeLabel = TextLayer()
    private let activeCount = TextLayer()
    private let clip = QuietLayer()
    private let body = QuietLayer()
    private let ring = QuietLayer()
    private let thumb = QuietLayer()
    private let footDivider = QuietLayer()
    private let movesDivider = QuietLayer()
    private let movesLayer = MovesLineLayer()
    let movesButton = MovesLineButton()
    let record: RecordView
    private let footMark = MarkLayer(mark: .dash)
    private let footName = TextLayer()
    let plate = WordmarkPlate()
    /// The plate is the sidebar's signature, not a button: it only takes the pointer for its hover.
    let plateHover = PlateHover()
    /// Settings, as a gear at the right end of the account line.
    let settingsButton = PlateButton()
    private let gear = IconLayer()
    private var gearLit = false
    private let accountView = AccountLineView()
    private var rowLayers: [String: RailRowLayer] = [:]
    private var texts: [TextLayer] = []
    private var actions: [ActionRowLayer] = []
    private var footNotes: [TextLayer] = []
    private let listHost = RailListHost()
    private var views: [RailTarget: RailRowView] = [:]

    public init(model: AppModel) {
        self.model = model
        now = { [clock = model.clock] in clock.now() }
        content = RailBuilder.content(model, now: model.clock.now())
        geometry = RailGeometry(size: CGSize(width: 218, height: 600), content: content)
        record = RecordView(model: model)
        super.init(frame: CGRect(x: 0, y: 0, width: 218, height: 600))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        buildLayers()
        addSubview(listHost)
        addSubview(accountView)
        addSubview(movesButton)
        addSubview(plateHover)
        addSubview(settingsButton)
        movesButton.onActivate = { [weak self] in self?.model.toggleRecord() }
        movesButton.returnFocus = { [weak self] in self?.window?.makeFirstResponder(nil) }
        settingsButton.onHighlight = { [weak self] on in
            guard let self else { return }
            gearLit = on
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gear.fillColor = palette[on ? .text : .textDim]
            CATransaction.commit()
        }
        settingsButton.ringInset = 2
        plateHover.onHover = { [weak self] on in
            self?.plate.hover(on, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        settingsButton.onActivate = { [weak self] in self?.openSettings() }
        settingsButton.returnFocus = { [weak self] in self?.window?.makeFirstResponder(nil) }
        settingsButton.toolTip = RailHelp.settings
        settingsButton.setAccessibilityHelp(RailHelp.settings)
        movesButton.setAccessibilityHelp(RailHelp.moves)
        listHost.setAccessibilityRole(.list)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Games")
        track()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
    }

    public override var isFlipped: Bool { true }
    public override func makeBackingLayer() -> CALayer { QuietLayer() }
    public override var acceptsFirstResponder: Bool { allowsFocus }
    public override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    // MARK: Placing and drawing

    /// Lays the rail out in `rect`, which is the rail's slot in the window.
    public func place(in rect: CGRect) {
        frame = rect
        apply()
    }

    /// The rail drawn offscreen at `size` and `scale`, with room round it for its shadow.
    public func still(size: CGSize, scale: CGFloat, appearance: Design.Appearance, margin: CGFloat = 20) -> CGImage? {
        appearanceOverride = appearance
        scaleOverride = scale
        defer {
            appearanceOverride = nil
            scaleOverride = nil
        }
        frame = CGRect(origin: .zero, size: size)
        apply()
        return RailStill.image(of: self, size: size, scale: scale, appearance: appearance, margin: margin)
    }

    var palette: RailPalette {
        if let appearanceOverride { return RailPalette(appearanceOverride) }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return RailPalette(dark ? .graphite : .day)
    }

    var scale: CGFloat { scaleOverride ?? window?.backingScaleFactor ?? 2 }
    var reduceMotionOverride: Bool?
    var reduceMotion: Bool { reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    public override func layout() {
        super.layout()
        apply()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        apply()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        apply()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        guard let window else { return }
        // The times in the rows are read when they are drawn, so a window coming forward draws them again.
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    // MARK: Following the model

    private func track() {
        let next = withObservationTracking {
            RailBuilder.content(model, now: now())
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        set(next)
    }

    /// Reads the model again and draws.
    func refresh() {
        set(RailBuilder.content(model, now: now()))
    }

    private func set(_ built: RailContent) {
        var next = built
        if let armed, !built.items.contains(where: { $0.id == armed && $0.canAnswer }) { self.armed = nil }
        next.armed = armed
        guard next != content else { return }
        content = next
        if let focused, !next.focusStops.contains(focused) { self.focused = nil }
        apply()
    }

    // MARK: Layers

    private func buildLayers() {
        guard let root = layer else { return }
        switchOutline.cornerRadius = RailMetrics.switchRadius
        switchOutline.cornerCurve = .continuous
        switchOutline.borderWidth = RailMetrics.hairline
        currentSegment.cornerRadius = RailMetrics.segmentRadius
        currentSegment.cornerCurve = .continuous
        clip.masksToBounds = true
        ring.cornerRadius = RailMetrics.rowRadius
        ring.cornerCurve = .continuous
        ring.borderWidth = RailMetrics.focusRing
        thumb.cornerRadius = RailMetrics.scrollMark / 2
        hoverPlate.cornerRadius = RailMetrics.segmentRadius
        hoverPlate.cornerCurve = .continuous
        hoverPlate.opacity = 0
        clip.addSublayer(body)
        clip.addSublayer(thumb)
        body.addSublayer(ring)
        for layer in [
            card, newGameLayer, hoverPlate, currentSegment, gamesTitle, watchTitle, puzzlesTitle, journeysTitle, gamesCount, watchClosedMark, routesRule, activeLabel,
            activeCount, clip, movesDivider, movesLayer, footDivider, footMark, footName, gear, plate,
        ] as [CALayer] { root.addSublayer(layer) }
        for icon in routeIcons { root.addSublayer(icon) }
    }

    private func pooledText(_ index: Int) -> TextLayer {
        while texts.count <= index {
            let layer = TextLayer()
            body.addSublayer(layer)
            texts.append(layer)
        }
        return texts[index]
    }

    private func pooledAction(_ index: Int) -> ActionRowLayer {
        while actions.count <= index {
            let layer = ActionRowLayer()
            body.addSublayer(layer)
            actions.append(layer)
        }
        return actions[index]
    }

    private func pooledNote(_ index: Int) -> TextLayer {
        while footNotes.count <= index {
            let layer = TextLayer()
            layer.isHidden = true
            self.layer?.addSublayer(layer)
            footNotes.append(layer)
        }
        return footNotes[index]
    }

    private func apply() {
        guard layer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let palette = palette
        let drawing = RailDrawing(palette: palette, scale: scale)
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        geometry = RailGeometry(size: size, content: content, scale: scale)
        scroll = min(max(0, scroll), geometry.maxScroll)

        card.frame = bounds
        card.update(size: size, appearance: palette.appearance)

        newGameLayer.frame = geometry.newGame
        newGameLayer.update(
            "New game", key: content.newGameKey, size: geometry.newGame.size, hovered: hovered == .newGame, drawing: drawing,
            prominent: true, reduceMotion: reduceMotion || window == nil)

        let routes: [(RailView, String, Icon, CGRect, TextLayer)] = [
            (.games, RailView.games.pageName, .checkerboard, geometry.gamesSegment, gamesTitle),
            (.puzzles, RailView.puzzles.pageName, .puzzlePiece, geometry.puzzlesSegment, puzzlesTitle),
            (.journeys, RailView.journeys.pageName, .path, geometry.journeysSegment, journeysTitle),
            (.watch, RailView.watch.pageName, .playCircle, geometry.watchSegment, watchTitle),
        ]
        currentSegment.backgroundColor = palette[.surfaceRaised]
        let current = routes.first { $0.0 == content.view }?.3 ?? geometry.gamesSegment
        Canvas.glide(currentSegment, to: current, reduce: reduceMotion || currentSegment.frame == .zero)
        for (index, (view, text, glyph, rect, title)) in routes.enumerated() {
            let on = view == content.view
            let hover = hovered == .segment(view) && !on
            let nudge: CGFloat = hover ? 2 : 0
            let icon = routeIcons[index]
            let placed = icon.position != .zero
            icon.set(glyph, size: 18, color: palette[on || hover ? .text : .textDim])
            Canvas.glide(icon, to: CGRect(x: rect.minX + 10 + nudge, y: rect.midY - 9, width: 18, height: 18), reduce: reduceMotion || !placed)
            title.set(text, font: RailFonts.name, color: palette[on || hover ? .text : .textDim], scale: scale)
            let titleFrame = CGRect(
                x: rect.minX + 38 + nudge, y: (rect.midY - title.lineHeight / 2).rounded(), width: rect.width - 70, height: title.lineHeight)
            Canvas.glide(title, to: titleFrame, reduce: reduceMotion)
        }
        hoverPlate.backgroundColor = palette[.rowHover]
        showHoverPlate(routes.first { hovered == .segment($0.0) && $0.0 != content.view }?.3)
        let watchClosed = model.libraryRefusal != nil && model.isSignedIn
        if watchClosed {
            watchTitle.set("Watch", font: RailFonts.name, color: palette[.textFaint], scale: scale)
            routeIcons[3].set(.playCircle, size: 18, color: palette[.textFaint])
        }
        watchClosedMark.isHidden = !watchClosed
        if watchClosed {
            let word = "closed"
            let wordWidth = RailFonts.width(word, font: RailFonts.data)
            watchClosedMark.set(word, font: RailFonts.data, color: palette[.textFaint], alignment: .right, scale: scale)
            watchClosedMark.place(x: geometry.watchSegment.maxX - 12 - wordWidth, centerY: geometry.watchSegment.midY, width: wordWidth)
        }
        let waiting = model.rows.filter { $0.group == .yourMove }.count
        gamesCount.isHidden = waiting == 0
        let countText = String(waiting)
        let countWidth = RailFonts.width(countText, font: RailFonts.data)
        gamesCount.set(countText, font: RailFonts.data, color: palette[.textFaint], alignment: .right, scale: scale)
        gamesCount.place(x: geometry.gamesSegment.maxX - 12 - countWidth, centerY: geometry.gamesSegment.midY, width: countWidth)
        routesRule.frame = geometry.routesRule
        routesRule.backgroundColor = palette[.hairline]
        let active = "ACTIVE GAMES"
        let activeWidth = RailFonts.width(active, font: RailFonts.data, kern: Canvas.sectionKern)
        activeLabel.set(active, font: RailFonts.data, color: palette[.textFaint], kern: Canvas.sectionKern, scale: scale)
        activeLabel.place(x: geometry.activeHeader.minX, centerY: geometry.activeHeader.midY, width: activeWidth)
        let activeNumber = String(content.items.filter { $0.kind != .finished }.count)
        let activeNumberWidth = RailFonts.width(activeNumber, font: RailFonts.data)
        activeCount.isHidden = content.items.isEmpty
        activeCount.set(activeNumber, font: RailFonts.data, color: palette[.textFaint], alignment: .right, scale: scale)
        activeCount.place(x: geometry.activeHeader.maxX - activeNumberWidth, centerY: geometry.activeHeader.midY, width: activeNumberWidth)

        applyList(palette: palette, drawing: drawing)
        applyMoves(palette: palette, drawing: drawing)
        applyAccount(palette: palette)
        plate.palette = palette.appearance
        plate.place(in: size, scale: scale)
        plateHover.frame = plate.frame
        plateHover.shape = plate.foot.path
        settingsButton.palette = palette.appearance
        syncViews()
    }

    private func applyList(palette: RailPalette, drawing: RailDrawing) {
        clip.frame = geometry.clip
        body.frame = CGRect(x: 0, y: -scroll, width: geometry.clip.width, height: max(geometry.clip.height, geometry.contentHeight))
        var textIndex = 0, actionIndex = 0
        var live = Set<String>()
        var moved = 0
        var ringFrame: CGRect?
        for entry in geometry.entries {
            switch entry.part {
            case .header(let title):
                let layer = pooledText(textIndex)
                textIndex += 1
                layer.isHidden = false
                layer.set(
                    title, font: RailFonts.label, color: palette[.textFaint], kern: RailFonts.labelKern, scale: scale)
                layer.place(x: entry.frame.minX, centerY: entry.frame.midY, width: entry.frame.width)
            case .lead(let text), .messageTitle(let text):
                let layer = pooledText(textIndex)
                textIndex += 1
                layer.isHidden = false
                layer.set(text, font: RailFonts.name, color: palette[.text], wraps: true, scale: scale)
                layer.block(x: entry.frame.minX, y: entry.frame.minY, width: entry.frame.width, lines: entry.lines)
                layer.frame.size.height = entry.frame.height
            case .messageNote(let text):
                let layer = pooledText(textIndex)
                textIndex += 1
                layer.isHidden = false
                layer.set(text, font: RailFonts.name, color: palette[.textDim], wraps: true, scale: scale)
                layer.frame = entry.frame
            case .messageAction(let action, let title):
                let layer = pooledAction(actionIndex)
                actionIndex += 1
                layer.isHidden = false
                layer.frame = entry.frame
                let tail = content.tail?.action == action ? content.tail : nil
                layer.update(title, key: tail?.key, size: entry.frame.size, hovered: hovered == .action(action), drawing: drawing)
                if hasKeyboardFocus, FocusVisibility.isVisible, tail != nil, focused == Self.tailFocus { ringFrame = entry.frame }
            case .row(let item):
                let layer = rowLayers[item.id] ?? {
                    let made = RailRowLayer()
                    body.insertSublayer(made, below: ring)
                    rowLayers[item.id] = made
                    return made
                }()
                live.insert(item.id)
                layer.isHidden = false
                if layer.frame != .zero, layer.frame.minY != entry.frame.minY, window != nil {
                    moved += 1
                    Canvas.glide(layer, to: entry.frame, reduce: reduceMotion, delay: Double(moved - 1) * Motion.beat)
                } else {
                    layer.frame = entry.frame
                }
                layer.update(item, size: entry.frame.size, hovered: hovered == .row(item.id), drawing: drawing, armed: content.armed == item.id)
                if hasKeyboardFocus, FocusVisibility.isVisible, focused == item.id { ringFrame = entry.frame }
            }
        }
        for index in textIndex..<texts.count { texts[index].isHidden = true }
        for index in actionIndex..<actions.count { actions[index].isHidden = true }
        for (id, layer) in rowLayers where !live.contains(id) {
            layer.removeFromSuperlayer()
            rowLayers[id] = nil
        }
        ring.isHidden = ringFrame == nil
        if let ringFrame {
            ring.frame = ringFrame
            ring.borderColor = palette[.text]
        }
        if geometry.maxScroll > 0 {
            let track = geometry.clip.height - 2 * RailMetrics.scrollMark
            let length = max(24, track * geometry.clip.height / geometry.contentHeight)
            let travel = track - length
            thumb.isHidden = false
            thumb.frame = CGRect(
                x: geometry.clip.width - 2 * RailMetrics.scrollMark, y: RailMetrics.scrollMark + travel * scroll / geometry.maxScroll,
                width: RailMetrics.scrollMark, height: length)
            thumb.backgroundColor = palette[.hairlineActive]
        } else {
            thumb.isHidden = true
        }
    }

    private func applyMoves(palette: RailPalette, drawing: RailDrawing) {
        let present = geometry.moves != nil
        syncMovesTip(geometry.movesLine)
        movesDivider.isHidden = !present
        movesLayer.isHidden = !present
        movesButton.isHidden = !present
        movesButton.palette = palette.appearance
        guard let moves = geometry.moves, let line = geometry.movesLine else { return }
        movesDivider.frame = CGRect(
            x: RailMetrics.padding, y: moves.minY, width: moves.width - 2 * RailMetrics.padding, height: RailMetrics.hairline)
        movesDivider.backgroundColor = palette[.hairline]
        movesLayer.frame = line
        movesLayer.update(key: movesKeyDrawn, size: line.size, hovered: hovered == .moves, drawing: drawing)
        movesButton.frame = line
        movesButton.setAccessibilityValue(movesWord)
    }

    private func applyAccount(palette: RailPalette) {
        let account = geometry.account
        footDivider.frame = CGRect(
            x: RailMetrics.padding, y: account.minY, width: account.width - 2 * RailMetrics.padding, height: RailMetrics.hairline)
        footDivider.backgroundColor = palette[.hairline]
        let centerY = account.minY + RailMetrics.footPad + RailMetrics.footLine / 2
        footMark.set(content.foot.mark, appearance: palette.appearance, animated: false)
        footMark.position = CGPoint(x: RailMetrics.padding + RailMetrics.markDiameter / 2, y: centerY)
        let nameX = RailMetrics.padding + RailMetrics.markDiameter + RailMetrics.markGap
        let gearBox = RailMetrics.gearSize + 2 * RailMetrics.gearPad
        let gearFrame = CGRect(
            x: account.maxX - RailMetrics.padding + RailMetrics.gearPad - gearBox, y: centerY - gearBox / 2, width: gearBox, height: gearBox)
        gear.set(.gearSix, size: RailMetrics.gearSize, color: palette[gearLit ? .text : .textDim])
        gear.position = CGPoint(x: gearFrame.midX, y: gearFrame.midY)
        settingsButton.frame = gearFrame
        footName.set(content.foot.name, font: RailFonts.name, color: palette[.text], truncation: .middle, scale: scale)
        footName.place(x: nameX, centerY: centerY, width: gearFrame.minX - RailMetrics.markGap - nameX)
        for (index, note) in geometry.accountNotes.enumerated() {
            let layer = pooledNote(index)
            layer.isHidden = false
            layer.set(note.text, font: RailFonts.label, color: palette[.textFaint], wraps: true, scale: scale)
            layer.frame = note.frame
        }
        for index in geometry.accountNotes.count..<footNotes.count { footNotes[index].isHidden = true }
        accountView.frame = account
        accountView.setAccessibilityLabel(([content.foot.name] + content.foot.notes).joined(separator: ". "))
    }

    // MARK: Row views

    private func syncViews() {
        var wanted: [(RailTarget, CGRect, Bool, String, NSAccessibility.Role)] = []
        wanted.append((.newGame, geometry.newGame, false, "New game", .button))
        // In drawn order, top to bottom, which is the order VoiceOver walks the subviews.
        wanted.append((.segment(.games), geometry.gamesSegment, false, RailView.games.pageName, .radioButton))
        wanted.append((.segment(.puzzles), geometry.puzzlesSegment, false, RailView.puzzles.pageName, .radioButton))
        wanted.append((.segment(.journeys), geometry.journeysSegment, false, RailView.journeys.pageName, .radioButton))
        wanted.append((.segment(.watch), geometry.watchSegment, false, RailView.watch.pageName, .radioButton))
        if let line = geometry.movesLine { wanted.append((.moves, line, false, "Moves", .button)) }
        for entry in geometry.entries {
            let local = entry.frame.offsetBy(dx: 0, dy: -scroll)
            switch entry.part {
            case .row(let item):
                wanted.append((.row(item.id), local, true, item.speech, .row))
            case .messageAction(let action, let title):
                wanted.append((.action(action), entry.frame.offsetBy(dx: 0, dy: geometry.clip.minY - scroll), false, title, .button))
            default: break
            }
        }
        var live = Set<RailTarget>()
        for (target, frame, inList, label, role) in wanted {
            live.insert(target)
            let view = views[target] ?? {
                let made = RailRowView(target: target, panel: self)
                views[target] = made
                (inList ? listHost : self as NSView).addSubview(made)
                return made
            }()
            if inList, view.superview !== listHost {
                view.removeFromSuperview()
                listHost.addSubview(view)
            }
            view.frame = frame
            view.setAccessibilityLabel(label)
            view.setAccessibilityRole(role)
            if target == .moves {
                view.setAccessibilityValue(movesWord)
                view.setAccessibilityHelp(RailHelp.moves)
            }
            if case .segment(let place) = target {
                let id: CommandID = switch place {
                case .games: .showGames
                case .watch: .showWatch
                case .puzzles: .showPuzzles
                case .journeys: .showJourneys
                }
                let help = RailHelp.words(id, title: label)
                if view.toolTip != help { view.toolTip = help }
                view.setAccessibilityHelp(help)
            }
            if case .row(let id) = target, let item = content.items.first(where: { $0.id == id }), item.canWithdraw {
                view.setAccessibilityCustomActions([
                    NSAccessibilityCustomAction(name: RailWords.withdraw) { [weak self] in
                        self?.activate(.withdraw(id))
                        return true
                    }
                ])
            }
            if case .row(let id) = target, let item = content.items.first(where: { $0.id == id }), item.canAnswer {
                view.setAccessibilityHelp(armed == id ? RailWords.armed : nil)
                view.setAccessibilityCustomActions([
                    NSAccessibilityCustomAction(name: "Accept") { [weak self] in
                        self?.activate(.accept(id))
                        return true
                    },
                    NSAccessibilityCustomAction(name: "Decline") { [weak self] in
                        self?.activate(.decline(id))
                        return true
                    },
                ])
            }
        }
        for (target, view) in views where !live.contains(target) {
            view.removeFromSuperview()
            views[target] = nil
            if hovered == target { hovered = nil }
        }
        listHost.frame = geometry.clip
        listHost.setAccessibilityLabel(content.view.pageName)
    }

    func rowView(_ target: RailTarget) -> RailRowView? { views[target] }

    // MARK: Pointer

    /// A plate under a route that is not the current one. It fades in, glides when the pointer moves on to the next
    /// route, and waits a skip window before it fades, so crossing the gap between two routes reads as one move.
    private func showHoverPlate(_ rect: CGRect?) {
        guard rect != hoverPlateRect else { return }
        hoverPlateRect = rect
        hoverLeave += 1
        guard let rect else {
            let leave = hoverLeave
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.skipWindow) { [weak self] in
                guard let self, self.hoverLeave == leave else { return }
                self.fadeHoverPlate(to: 0)
            }
            return
        }
        Canvas.glide(hoverPlate, to: rect, reduce: reduceMotion || hoverPlate.opacity == 0)
        fadeHoverPlate(to: 1)
    }

    private func fadeHoverPlate(to target: Float) {
        guard hoverPlate.opacity != target else { return }
        let from = hoverPlate.presentation()?.opacity ?? hoverPlate.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverPlate.opacity = target
        CATransaction.commit()
        guard !reduceMotion, window != nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = target
        fade.duration = Motion.markDuration
        fade.timingFunction = CAMediaTimingFunction(
            controlPoints: Motion.markCurve.x1, Motion.markCurve.y1, Motion.markCurve.x2, Motion.markCurve.y2)
        hoverPlate.add(fade, forKey: "fade")
    }

    func pointerEntered(_ target: RailTarget) {
        guard hovered != target else { return }
        hovered = target
        apply()
    }

    func pointerExited(_ target: RailTarget) {
        guard hovered == target else { return }
        hovered = nil
        apply()
    }

    func isSelected(_ target: RailTarget) -> Bool {
        switch target {
        case .segment(let view): content.view == view
        case .row(let id): content.items.first { $0.id == id }?.isActive ?? false
        default: false
        }
    }

    /// What lies under a point of the card, with y counted down from its top.
    func target(at point: CGPoint) -> RailTarget? {
        if geometry.newGame.contains(point) { return .newGame }
        if geometry.gamesSegment.insetBy(dx: -2, dy: -3).contains(point) { return .segment(.games) }
        if geometry.watchSegment.insetBy(dx: -2, dy: -3).contains(point) { return .segment(.watch) }
        if geometry.puzzlesSegment.insetBy(dx: -2, dy: -3).contains(point) { return .segment(.puzzles) }
        if geometry.journeysSegment.insetBy(dx: -2, dy: -3).contains(point) { return .segment(.journeys) }
        if geometry.movesLine?.contains(point) == true { return .moves }
        guard geometry.clip.contains(point) else { return nil }
        let local = CGPoint(x: point.x, y: point.y - geometry.clip.minY + scroll)
        for entry in geometry.entries where entry.frame.contains(local) {
            switch entry.part {
            case .row(let item):
                let inside = CGPoint(x: local.x - entry.frame.minX, y: local.y - entry.frame.minY)
                if item.canAnswer {
                    let buttons = RailGeometry.answerButtons(width: entry.frame.width, armed: content.armed == item.id)
                    if buttons.accept.contains(inside) { return .accept(item.id) }
                    if buttons.decline.contains(inside) { return .decline(item.id) }
                }
                if item.canWithdraw, RailGeometry.withdrawButton(width: entry.frame.width).contains(inside) { return .withdraw(item.id) }
                return .row(item.id)
            case .messageAction(let action, _): return .action(action)
            default: return nil
            }
        }
        return nil
    }

    public override func mouseDown(with event: NSEvent) {
        pressed = target(at: convert(event.locationInWindow, from: nil))
        if pressed == .newGame { Canvas.press(newGameLayer, down: true, reduce: reduceMotion) }
    }

    public override func mouseUp(with event: NSEvent) {
        let released = target(at: convert(event.locationInWindow, from: nil))
        if pressed == .newGame { Canvas.press(newGameLayer, down: false, reduce: reduceMotion) }
        defer { pressed = nil }
        guard let pressed, pressed == released else { return }
        activate(pressed)
    }

    public override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        scrollBy(-delta)
    }

    func scrollBy(_ delta: CGFloat) {
        let next = min(max(0, scroll + delta), geometry.maxScroll)
        guard next != scroll else { return }
        scroll = next
        apply()
    }

    // MARK: Acting

    func activate(_ target: RailTarget) {
        let model = self.model
        disarm()
        switch target {
        case .newGame: start { await model.run(.newGame) }
        case .moves: model.toggleRecord()
        case .segment(let view): if let task = model.showPlace(view) { pending = task }
        case .accept(let id): start { await model.acceptChallenge(id: id) }
        case .decline(let id): start { await model.declineChallenge(id: id) }
        case .withdraw(let id): model.cancelSeek(id: id)
        case .action(let action):
            switch action {
            case .signIn: start { await model.run(.signIn) }
            case .newGame: start { await model.run(.newGame) }
            case .tryAgain: start { await model.refresh() }
            case .showWatch: model.railView = .watch
            case .allGames: start { await model.run(.findFamousGame) }
            case .nextPuzzle: pending = RailOpen.nextPuzzle(model: model, openURL: openURL)
            case .allFinished: start { await model.run(.findGame) }
            }
        case .row(let id):
            guard let item = content.items.first(where: { $0.id == id }) else { return }
            open(item)
        }
    }

    func openSettings() {
        let model = self.model
        start { await model.run(.settings) }
    }

    func open(_ item: RailItem) {
        if let task = RailOpen.run(item, model: model, openURL: openURL) { pending = task }
    }

    private func start(_ work: @escaping @MainActor () async -> some Any) {
        pending = Task { @MainActor in _ = await work() }
    }

    // MARK: Keys

    /// Takes the keys, as pli's Cmd-L does for its sidebar. The first row to land on is the open game's row.
    @discardableResult
    public func focusList() -> Bool {
        allowsFocus = true
        if window?.makeFirstResponder(self) == true {
            hasKeyboardFocus = true
            if focused == nil { focused = content.items.first(where: \.isActive)?.id ?? content.items.first?.id }
            apply()
            return true
        }
        allowsFocus = false
        return false
    }

    /// Takes the keys onto the plate, which Return or Space then presses.
    @discardableResult
    func focusSettings() -> Bool {
        settingsButton.allowsFocus = true
        if window?.makeFirstResponder(settingsButton) == true { return true }
        settingsButton.allowsFocus = false
        return false
    }

    /// Takes the keys onto Moves' first line, which Return or Space then presses.
    @discardableResult
    func focusMovesLine() -> Bool {
        movesButton.allowsFocus = true
        if window?.makeFirstResponder(movesButton) == true { return true }
        movesButton.allowsFocus = false
        return false
    }

    /// Moves' key, drawn only while it can do something: under a span too short for the list it would toggle a choice
    /// nobody can see.
    var movesKeyDrawn: String? { geometry.movesShown || content.moves == .hidden ? content.movesKey : nil }

    private var movesWord: String { geometry.movesShown ? "Shown" : "Hidden" }

    /// True while Moves shows its list and foot, which the sidebar's height may refuse whatever was chosen.
    var movesAreDrawn: Bool { geometry.movesShown }
    var hasMovesLine: Bool { geometry.movesLine != nil }

    public override func becomeFirstResponder() -> Bool {
        guard allowsFocus else { return false }
        hasKeyboardFocus = true
        return true
    }

    public override func resignFirstResponder() -> Bool {
        allowsFocus = false
        hasKeyboardFocus = false
        disarm()
        return true
    }

    public override func keyDown(with event: NSEvent) {
        let blocked: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.isDisjoint(with: blocked), let key = Self.listKey(for: event), handle(key) else {
            return super.keyDown(with: event)
        }
    }

    enum ListKey { case up, down, open, remove, escape }

    static func listKey(for event: NSEvent) -> ListKey? {
        switch event.keyCode {
        case 126: .up
        case 125: .down
        case 36, 76: .open
        case 51, 117: .remove
        case 53: .escape
        default: nil
        }
    }

    @discardableResult
    func handle(_ key: ListKey) -> Bool {
        let items = content.items
        switch key {
        case .up, .down:
            let stops = content.focusStops
            guard !stops.isEmpty else { return false }
            let index = focused.flatMap { stops.firstIndex(of: $0) }
            let next = index.map { min(max(0, $0 + (key == .down ? 1 : -1)), stops.count - 1) } ?? 0
            disarm()
            focused = stops[next]
            reveal(stops[next])
            apply()
            return true
        case .open:
            if focused == Self.tailFocus, let tail = content.tail {
                activate(.action(tail.action))
                return true
            }
            guard let id = focused, let item = items.first(where: { $0.id == id }) else { return false }
            if item.canAnswer {
                // Return alone would accept a game by accident, so the first press only asks.
                if armed == id { activate(.accept(id)) } else { arm(id) }
            } else {
                open(item)
            }
            return true
        case .remove:
            guard let id = focused, let item = items.first(where: { $0.id == id }) else { return false }
            if item.canAnswer { activate(.decline(id)) } else if item.canWithdraw { activate(.withdraw(id)) } else { return false }
            return true
        case .escape:
            disarm()
            hasKeyboardFocus = false
            allowsFocus = false
            window?.makeFirstResponder(nil)
            return true
        }
    }

    private func arm(_ id: String) {
        armed = id
        refresh()
        reveal(id)
        apply()
    }

    func disarm() {
        guard armed != nil else { return }
        armed = nil
        refresh()
    }

    private func reveal(_ id: String) {
        guard let entry = geometry.entries.first(where: {
            switch $0.part {
            case .row(let item): item.id == id
            case .messageAction: id == Self.tailFocus
            default: false
            }
        })
        else { return }
        if entry.frame.minY < scroll { scroll = entry.frame.minY }
        if entry.frame.maxY > scroll + geometry.clip.height { scroll = entry.frame.maxY - geometry.clip.height }
        scroll = min(max(0, scroll), geometry.maxScroll)
    }

    /// Cmd-1 to Cmd-9 open the rows they name, wherever focus is, as the menu does.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let characters = event.charactersIgnoringModifiers, let number = Int(characters),
              (1...9).contains(number), let id = CommandID.allCases.first(where: { $0.rowNumber == number })
        else { return super.performKeyEquivalent(with: event) }
        let model = self.model
        start { await model.run(id) }
        return true
    }
}

/// Holds the row views of the list, clipped to the list's area so a row scrolled out of sight tracks nothing.
extension RailView {
    /// The name the rail draws on the route to this page.
    var pageName: String {
        switch self {
        case .games: "Games"
        case .watch: "Watch"
        case .puzzles: "Puzzles"
        case .journeys: "Journeys"
        }
    }
}

final class RailListHost: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

/// The account line for the screen reader. It draws nothing and takes no click.
final class AccountLineView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension RailPanel: FocusRingHost {
    func focusVisibilityChanged() { apply() }
}
