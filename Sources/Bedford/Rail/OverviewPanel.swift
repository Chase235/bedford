import AppKit
import Design
import Observation
import QuartzCore
import Rules

enum OverviewContent: Hashable, Sendable {
    /// The tiles in their containers' order, whether they are the library in Watch, and the containers.
    case tiles([RailItem], watch: Bool, groups: [OverviewGroup])
    case message(RailMessage)

    var items: [RailItem] {
        if case .tiles(let items, _, _) = self { return items }
        return []
    }
}

extension RailBuilder {
    static func overview(_ model: AppModel, now: ContinuousClock.Instant) -> OverviewContent {
        if model.railView == .watch { return watchPage(model) }
        if model.railView == .puzzles { return puzzleMessage(model) }
        if model.railView == .journeys { return journeysPage(model) }
        return gamesPage(model, now: now)
    }

    private static func themed(_ items: [RailItem], _ model: AppModel, prefix: String = "") -> [RailItem] {
        items.map { item in
            var item = item
            item.theme = model.boardTheme(for: prefix + item.id)
            return item
        }
    }

    static func gamesPage(_ model: AppModel, now: ContinuousClock.Instant) -> OverviewContent {
        let all = themed(items(model, now: now), model)
        func rows(_ group: RowGroup) -> [RailItem] {
            model.rows.enumerated().filter { $0.element.group == group }.map { all[$0.offset] }
        }
        let challenges = rows(.challenges)
        let yours = rows(.yourMove).filter { $0.kind == .game }
        let waiting = rows(.waiting).filter { $0.kind == .game }
        let finished = rows(.finished)
        let next = CommandID.nextGame.shortcut.map { "Next game that needs a move  " + $0.display }
        let finder = CommandID.findGame.shortcut.map { "All finished games  " + $0.display }
        var sections: [(OverviewGroup, [RailItem])] = []
        func add(_ title: String, _ items: [RailItem], hint: String? = nil, rows: Bool = false) {
            guard !items.isEmpty else { return }
            sections.append((OverviewGroup(title: title, count: items.count, hint: hint, rows: rows), items))
        }
        switch model.gamesChip {
        case .all:
            add(RowGroup.challenges.title, challenges, rows: true)
            add(RowGroup.yourMove.title, yours, hint: next)
            add(RowGroup.waiting.title, waiting)
        case .yourMove: add(RowGroup.yourMove.title, yours, hint: next)
        case .waiting: add(RowGroup.waiting.title, waiting)
        case .challenges: add(RowGroup.challenges.title, challenges, rows: true)
        case .finished: add(RowGroup.finished.title, finished, hint: finder)
        }
        if sections.isEmpty { return .message(message(model, overview: true) ?? RailMessage.noGames) }
        return .tiles(sections.flatMap(\.1), watch: false, groups: sections.map(\.0))
    }

    static func watchPage(_ model: AppModel) -> OverviewContent {
        if let refusal = model.libraryRefusal {
            return .message(RailMessage(title: "Closed for now", note: Words.refusal(refusal, closing: "Watch"), actions: []))
        }
        let library = themed(libraryItems(model).map(\.item), model, prefix: "watch:")
        let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let finder = CommandID.findFamousGame.shortcut.map { "Find a classic game  " + $0.display }
        var sections: [(OverviewGroup, [RailItem])] = []
        switch model.watchChip {
        case .thisMonth:
            let shelf = model.shelfRows.compactMap { byID[$0.id] }
            if !shelf.isEmpty { sections.append((OverviewGroup(title: "This month", count: shelf.count, hint: finder), shelf)) }
        case .kept:
            let kept = model.kept.compactMap { byID[$0.id] }
            if !kept.isEmpty { sections.append((OverviewGroup(title: "Kept", count: kept.count), kept)) }
        case .allGames:
            var order: [String] = []
            var byEra: [String: [RailItem]] = [:]
            for (era, item) in libraryItems(model) {
                if byEra[era] == nil { order.append(era) }
                byEra[era, default: []].append(byID[item.id] ?? item)
            }
            sections = order.map { (OverviewGroup(title: $0, count: byEra[$0]?.count ?? 0, hint: $0 == order.first ? finder : nil), byEra[$0] ?? []) }
        }
        if sections.isEmpty {
            let title = model.watchChip == .kept ? "Nothing kept yet" : "No games in the library"
            return .message(RailMessage(title: title, note: nil, actions: []))
        }
        return .tiles(sections.flatMap(\.1), watch: true, groups: sections.map(\.0))
    }
}

/// One tile: a small board and under it one line, the state mark, the opponent and the time left.
final class TileLayer: QuietLayer {
    private let board = QuietLayer()
    private let seat = QuietLayer()
    private let frameRing = QuietLayer()
    private let title = TextLayer()
    private let time = TextLayer()
    private var mark: MarkLayer?

    override init() {
        super.init()
        for layer in [board, seat, frameRing, title, time] { addSublayer(layer) }
        seat.isHidden = true
        frameRing.isHidden = true
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(
        _ item: RailItem, image: CGImage?, grid: OverviewGrid, isTarget: Bool, drawing: RailDrawing,
        increasedContrast: Bool
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let palette = drawing.palette
        let side = grid.boardSide
        board.frame = CGRect(x: 0, y: 0, width: side, height: side)
        board.contentsScale = drawing.scale
        if board.contents as AnyObject? !== image { board.contents = image }

        seat.isHidden = !isTarget
        frameRing.isHidden = !isTarget
        if isTarget {
            let extra = increasedContrast ? Metrics.Marks.increasedContrastStroke : 0
            let stroke = Metrics.Marks.frameStroke + extra
            let outset = Metrics.Marks.frameInset + stroke
            frameRing.frame = board.frame.insetBy(dx: -outset, dy: -outset)
            frameRing.borderWidth = stroke
            frameRing.borderColor = palette.tokens.pieceLight.cgColor()
            let seatWidth = stroke + 2 * Metrics.Marks.frameSeat
            seat.frame = board.frame.insetBy(dx: -outset - Metrics.Marks.frameSeat, dy: -outset - Metrics.Marks.frameSeat)
            seat.borderWidth = seatWidth
            seat.borderColor = palette.tokens.keyline.cgColor()
        }

        let centerY = side + RailMetrics.captionGap + RailMetrics.captionHeight / 2
        var left: CGFloat = 0
        if let state = item.mark {
            let layer = mark ?? MarkLayer(mark: state)
            if mark == nil {
                mark = layer
                addSublayer(layer)
            }
            layer.set(state, appearance: palette.appearance, animated: drawing.animatesMarks)
            layer.isHidden = false
            layer.position = CGPoint(x: RailMetrics.markDiameter / 2, y: centerY)
            left = RailMetrics.markDiameter + RailMetrics.markGap
        } else {
            mark?.isHidden = true
        }
        var right = side
        var trailing = Self.caption(item)
        if item.isDimmed, !trailing.isEmpty {
            // The name matters more than the note on a tile that cannot hold both.
            let name = RailFonts.width(item.title, font: RailFonts.name)
            let fits = { (text: String) in left + name + RailMetrics.nameGap + RailFonts.width(text, font: RailFonts.data) <= side }
            trailing = [trailing, "lichess.org"].first(where: fits) ?? ""
        }
        if !trailing.isEmpty {
            let width = RailFonts.width(trailing, font: RailFonts.data)
            time.isHidden = false
            time.set(trailing, font: RailFonts.data, color: palette[.textFaint], alignment: .right, scale: drawing.scale)
            time.place(x: right - width, centerY: centerY, width: width)
            right -= width + RailMetrics.nameGap
        } else {
            time.isHidden = true
        }
        let dim = item.isFinished || item.isDimmed
        title.set(
            item.title, font: RailFonts.name, color: palette[dim ? .textFaint : .text], truncation: .middle,
            scale: drawing.scale)
        title.place(x: left, centerY: centerY, width: right - left)
    }

    /// What sits at the right of a tile's line.
    static func caption(_ item: RailItem) -> String {
        if item.isDimmed { return "Open on lichess.org" }
        if let time = item.timeLeft { return time }
        return item.isFinished && item.opens != .watch ? item.secondLine : ""
    }
}

/// The overview: when no game is open, the board's module shows every game in the current view as a small board. One
/// tile carries the target frame, the arrow keys move it, and Return or a click opens the game. It lays itself out in
/// the rectangle it is given and draws offscreen with no window of its own. Small boards are drawn once and kept, and
/// nothing here animates or redraws at rest.
@MainActor
public final class OverviewPanel: NSView {
    let model: AppModel
    let now: () -> ContinuousClock.Instant
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private(set) var pending: Task<Void, Never>?

    public var appearanceOverride: Design.Appearance? {
        didSet { if appearanceOverride != oldValue { apply() } }
    }

    public var scaleOverride: CGFloat? {
        didSet { if scaleOverride != oldValue { apply() } }
    }

    /// Increase Contrast, which a still can pin.
    public var increasedContrastOverride: Bool? {
        didSet { if increasedContrastOverride != oldValue { apply() } }
    }

    private(set) var content: OverviewContent
    private(set) var grid = OverviewGrid(count: 0, in: .zero)
    private(set) var scroll: CGFloat = 0
    /// The tile that carries the target frame. It is kept by id, so a list that changes never moves it to another game.
    private(set) var target: String?
    private var pressed: Int?
    /// The target frame stands outside its board, so the clip reaches past the module by the room the frame needs.
    static let frameRoom = RailMetrics.tileGap / 2
    private let clip = QuietLayer()
    private let body = QuietLayer()
    let thumb = QuietLayer()
    private var tiles: [String: TileLayer] = [:]
    private var texts: [TextLayer] = []
    private var actions: [ActionRowLayer] = []
    private(set) var messageActions: [(action: RailAction, frame: CGRect)] = []
    private(set) var pressedAction: Int?
    private var elements: [TileElement] = []
    private var containerLayers: [ContainerLayer] = []
    private var challengeRows: [ChallengeRowLayer] = []
    private var answerHits: [(id: String, accept: Bool, frame: CGRect)] = []
    var hoverViews: [String: TileHoverView] = [:]
    /// Clips the hover views to the panel, so a tile scrolled out of sight takes no hover.
    let hoverHost = RailListHost(frame: .zero)
    var hoveredTile: String?
    let hoverBand = QuietLayer()
    var willOpenTile: ((String) -> Void)?
    var openEnded: (() -> Void)?

    public init(model: AppModel) {
        self.model = model
        now = { [clock = model.clock] in clock.now() }
        content = RailBuilder.overview(model, now: model.clock.now())
        super.init(frame: CGRect(x: 0, y: 0, width: 801, height: 801))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        clip.masksToBounds = true
        thumb.cornerRadius = RailMetrics.scrollMark / 2
        layer?.addSublayer(clip)
        clip.addSublayer(body)
        body.addSublayer(hoverBand)
        hoverBand.isHidden = true
        layer?.addSublayer(thumb)
        addSubview(hoverHost)
        setAccessibilityRole(.grid)
        setAccessibilityLabel(model.railView.pageName)
        track()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override func makeBackingLayer() -> CALayer { QuietLayer() }
    public override var acceptsFirstResponder: Bool { true }
    public override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    /// Lays the overview out in `rect`, which is the board's module.
    public func place(in rect: CGRect) {
        frame = rect
    }

    public func still(size: CGSize, scale: CGFloat, appearance: Design.Appearance) -> CGImage? {
        appearanceOverride = appearance
        scaleOverride = scale
        defer {
            appearanceOverride = nil
            scaleOverride = nil
        }
        frame = CGRect(origin: .zero, size: size)
        apply()
        return RailStill.image(of: self, size: size, scale: scale, appearance: appearance)
    }

    var palette: RailPalette {
        if let appearanceOverride { return RailPalette(appearanceOverride) }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return RailPalette(dark ? .graphite : .day)
    }

    var scale: CGFloat { scaleOverride ?? window?.backingScaleFactor ?? 2 }
    var increasedContrast: Bool { increasedContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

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
        if window != nil { refresh() }
    }

    // MARK: Following the model

    private func track() {
        let next = withObservationTracking {
            RailBuilder.overview(model, now: now())
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        set(next)
    }

    func refresh() {
        set(RailBuilder.overview(model, now: now()))
    }

    private func set(_ next: OverviewContent) {
        guard next != content else { return }
        content = next
        apply()
    }

    // MARK: Drawing

    private func targetIndex(in items: [RailItem]) -> Int {
        guard !items.isEmpty else { return 0 }
        let firstTile = items.firstIndex { $0.kind != .challenge } ?? 0
        return target.flatMap { id in items.firstIndex { $0.id == id } } ?? firstTile
    }

    func apply() {
        guard layer != nil else { return }
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let palette = palette
        let drawing = RailDrawing(palette: palette, scale: scale)
        clip.frame = bounds.insetBy(dx: -Self.frameRoom, dy: -Self.frameRoom)
        switch content {
        case .tiles(let items, _, let groups):
            applyTiles(items, groups: groups, size: size, palette: palette, drawing: drawing)
        case .message(let message):
            applyMessage(message, size: size, palette: palette, drawing: drawing)
        }
        syncElements()
    }

    private func applyTiles(_ items: [RailItem], groups: [OverviewGroup], size: CGSize, palette: RailPalette, drawing: RailDrawing) {
        grid = OverviewGrid(groups: groups, in: size)
        applyContainers(groups)
        scroll = min(max(0, scroll), grid.maxScroll)
        messageActions = []
        for text in texts { text.isHidden = true }
        for action in actions { action.isHidden = true }
        body.frame = CGRect(x: Self.frameRoom, y: Self.frameRoom - scroll, width: size.width, height: max(size.height, grid.contentHeight))
        let current = targetIndex(in: items)
        if target == nil || !items.contains(where: { $0.id == target }) { target = items.isEmpty ? nil : items[current].id }
        var live = Set<String>()
        answerHits = []
        var rowIndex = 0
        for (index, item) in items.enumerated() where grid.isRow(index) {
            let row = challengeRow(rowIndex)
            rowIndex += 1
            row.isHidden = false
            let frame = grid.frame(of: index)
            let buttons = row.update(item, frame: frame, scale: scale)
            answerHits.append((item.id, true, buttons.accept.offsetBy(dx: frame.minX, dy: frame.minY)))
            answerHits.append((item.id, false, buttons.decline.offsetBy(dx: frame.minX, dy: frame.minY)))
        }
        for index in rowIndex..<challengeRows.count { challengeRows[index].isHidden = true }
        for (index, item) in items.enumerated() where !grid.isRow(index) {
            live.insert(item.id)
            let layer = tiles[item.id] ?? {
                let made = TileLayer()
                body.addSublayer(made)
                tiles[item.id] = made
                return made
            }()
            layer.isHidden = false
            layer.frame = grid.frame(of: index)
            let image = MiniBoard.image(
                position: item.position, lastMove: item.lastMove, side: item.side, square: grid.square, scale: Int(scale.rounded()),
                appearance: palette.appearance, increasedContrast: increasedContrast, theme: item.theme, pieceSet: model.pieceSet)
            layer.update(
                item, image: image, grid: grid, isTarget: item.id == target, drawing: drawing, increasedContrast: increasedContrast)
        }
        for (id, layer) in tiles where !live.contains(id) {
            layer.removeFromSuperlayer()
            tiles[id] = nil
        }
        syncHover()
        if grid.scrolls {
            let track = size.height - 2 * RailMetrics.scrollMark
            let length = max(24, track * size.height / grid.contentHeight)
            thumb.isHidden = false
            thumb.frame = CGRect(
                x: size.width + RailMetrics.scrollMark,
                y: RailMetrics.scrollMark + (track - length) * scroll / grid.maxScroll, width: RailMetrics.scrollMark,
                height: length)
            thumb.backgroundColor = palette[.hairlineActive]
        } else {
            thumb.isHidden = true
        }
    }

    private func applyMessage(_ message: RailMessage, size: CGSize, palette: RailPalette, drawing: RailDrawing) {
        grid = OverviewGrid(count: 0, in: size)
        applyContainers([])
        for row in challengeRows { row.isHidden = true }
        answerHits = []
        messageActions = []
        scroll = 0
        thumb.isHidden = true
        for layer in tiles.values { layer.removeFromSuperlayer() }
        tiles = [:]
        dropHover()
        body.frame = bounds.offsetBy(dx: Self.frameRoom, dy: Self.frameRoom)
        let column = min(size.width - 2 * RailMetrics.padding, 360)
        let x = ((size.width - column) / 2).rounded(.down)
        let titleLines = RailFonts.lines(message.title, font: RailFonts.display, width: column)
        let titleHeight = RailMetrics.messageLine * CGFloat(titleLines)
        var noteHeight: CGFloat = 0
        var noteLines = 0
        if let note = message.note {
            noteLines = RailFonts.lines(note, font: RailFonts.name, width: column)
            noteHeight = (RailFonts.name.pointSize * 1.4 * CGFloat(noteLines)).rounded(.up) + RailMetrics.messageGap
        }
        var hintHeight: CGFloat = 0
        if let hint = message.hint {
            hintHeight = (RailFonts.name.pointSize * 1.4 * CGFloat(RailFonts.lines(hint, font: RailFonts.name, width: column))).rounded(.up)
                + RailMetrics.messageGap
        }
        let buttonWidth = min(column, 220)
        let actionsHeight = message.actions.isEmpty
            ? 0 : CGFloat(message.actions.count) * RailMetrics.actionRow
                + CGFloat(message.actions.count - 1) * RailMetrics.messageGap + RailMetrics.messageGap * 2
        var y = ((size.height - (titleHeight + noteHeight + hintHeight + actionsHeight)) / 2).rounded(.down)
        for text in texts { text.isHidden = true }
        let title = text(0)
        title.isHidden = false
        title.set(message.title, font: RailFonts.display, color: palette[.text], alignment: .center, wraps: true, scale: scale)
        title.frame = CGRect(x: x, y: y, width: column, height: titleHeight)
        y += titleHeight
        if let note = message.note {
            y += RailMetrics.messageGap
            let layer = text(1)
            layer.isHidden = false
            layer.set(note, font: RailFonts.name, color: palette[.textDim], alignment: .center, wraps: true, scale: scale)
            layer.frame = CGRect(x: x, y: y, width: column, height: noteHeight - RailMetrics.messageGap)
            y += noteHeight - RailMetrics.messageGap
        }
        if let hint = message.hint {
            y += RailMetrics.messageGap
            let layer = text(2)
            layer.isHidden = false
            layer.set(hint, font: RailFonts.name, color: palette[.textFaint], alignment: .center, wraps: true, scale: scale)
            layer.frame = CGRect(x: x, y: y, width: column, height: hintHeight - RailMetrics.messageGap)
            y += hintHeight - RailMetrics.messageGap
        }
        var live = 0
        for (index, entry) in message.actions.enumerated() {
            y += index == 0 ? RailMetrics.messageGap * 2 : RailMetrics.messageGap
            let layer = action(index)
            layer.isHidden = false
            let frame = CGRect(x: ((size.width - buttonWidth) / 2).rounded(.down), y: y, width: buttonWidth, height: RailMetrics.actionRow)
            layer.frame = frame
            let lead = entry.action == .newGame
            layer.update(
                entry.title, key: lead ? CommandID.newGame.shortcut?.display : nil, size: frame.size,
                hovered: hoveredTile == Self.actionHoverID(index), drawing: drawing, centered: true, prominent: lead,
                reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || window == nil)
            messageActions.append((entry.action, frame))
            y += RailMetrics.actionRow
            live += 1
        }
        for index in live..<actions.count { actions[index].isHidden = true }
        syncHover()
    }

    private func applyContainers(_ groups: [OverviewGroup]) {
        while containerLayers.count < groups.count {
            let layer = ContainerLayer()
            body.insertSublayer(layer, at: 0)
            containerLayers.append(layer)
        }
        for (index, layer) in containerLayers.enumerated() {
            guard groups.indices.contains(index) else { layer.isHidden = true; continue }
            layer.isHidden = false
            let group = groups[index]
            layer.update(frame: grid.containers[index], title: group.title, count: group.figure ?? String(group.count), hint: group.hint, scale: scale)
        }
    }

    private func challengeRow(_ index: Int) -> ChallengeRowLayer {
        while challengeRows.count <= index {
            let layer = ChallengeRowLayer()
            body.addSublayer(layer)
            challengeRows.append(layer)
        }
        return challengeRows[index]
    }

    private func text(_ index: Int) -> TextLayer {
        while texts.count <= index {
            let layer = TextLayer()
            body.addSublayer(layer)
            texts.append(layer)
        }
        return texts[index]
    }

    private func action(_ index: Int) -> ActionRowLayer {
        while actions.count <= index {
            let layer = ActionRowLayer()
            body.addSublayer(layer)
            actions.append(layer)
        }
        return actions[index]
    }

    // MARK: Accessibility

    private final class TileElement: NSAccessibilityElement {
        var open: (() -> Void)?
        override func accessibilityPerformPress() -> Bool {
            open?()
            return true
        }
    }

    private func syncElements() {
        let items = content.items
        var made: [TileElement] = []
        for (index, item) in items.enumerated() {
            let element = elements.indices.contains(index) ? elements[index] : TileElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.cell)
            element.setAccessibilityLabel(item.speech)
            element.setAccessibilityFrameInParentSpace(grid.frame(of: index).offsetBy(dx: 0, dy: -scroll))
            element.setAccessibilitySelected(item.id == target)
            element.open = { [weak self] in self?.open(item) }
            made.append(element)
        }
        if case .message(let message) = content {
            for (index, entry) in message.actions.enumerated() where messageActions.indices.contains(index) {
                let element = TileElement()
                element.setAccessibilityParent(self)
                element.setAccessibilityRole(.button)
                element.setAccessibilityLabel(entry.title)
                element.setAccessibilityFrameInParentSpace(messageActions[index].frame)
                let action = entry.action
                element.open = { [weak self] in self?.perform(action) }
                made.append(element)
            }
        }
        elements = made
        if case .message(let message) = content {
            setAccessibilityLabel(message.title)
            setAccessibilityValue([message.note, message.hint].compactMap { $0 }.joined(separator: " "))
        } else {
            setAccessibilityLabel(model.railView.pageName)
            setAccessibilityValue(nil)
        }
    }

    public override func accessibilityChildren() -> [Any]? { elements }

    // MARK: Keys and the pointer

    func moveTarget(_ direction: OverviewGrid.Direction) {
        let items = content.items
        guard !items.isEmpty else { return }
        let here = targetIndex(in: items)
        let next = grid.move(here, direction)
        target = items[grid.isRow(next) ? here : next].id
        reveal(next)
        apply()
    }

    private func reveal(_ index: Int) {
        let tile = grid.frame(of: index)
        if tile.minY < scroll { scroll = tile.minY }
        if tile.maxY > scroll + bounds.height { scroll = tile.maxY - bounds.height }
        scroll = min(max(0, scroll), grid.maxScroll)
    }

    func tileSelect(_ id: String) {
        guard content.items.contains(where: { $0.id == id }) else { return }
        target = id
        apply()
    }

    func openTarget() {
        let items = content.items
        guard !items.isEmpty else { return }
        open(items[targetIndex(in: items)])
    }

    private func open(_ item: RailItem) {
        guard let task = RailOpen.run(item, model: model, openURL: openURL) else { return }
        pending = task
        willOpenTile?(item.id)
        Task { @MainActor [weak self] in
            await task.value
            self?.openEnded?()
        }
    }

    /// A tile's board square in the panel's coordinates, or nil when the tile is not in the grid or not wholly in view.
    func boardRect(of id: String) -> CGRect? {
        if grid.size != bounds.size { apply() }
        guard let index = content.items.firstIndex(where: { $0.id == id }) else { return nil }
        let rect = grid.board(of: index).offsetBy(dx: 0, dy: -scroll)
        return TileTravel.isInView(rect, within: bounds) ? rect : nil
    }

    public override func keyDown(with event: NSEvent) {
        let blocked: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.isDisjoint(with: blocked) else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 123: moveTarget(.left)
        case 124: moveTarget(.right)
        case 125: moveTarget(.down)
        case 126: moveTarget(.up)
        case 36, 76: openTarget()
        default: super.keyDown(with: event)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pressed = grid.index(at: CGPoint(x: point.x, y: point.y + scroll))
        if let pressed, content.items.indices.contains(pressed), let tile = tiles[content.items[pressed].id] {
            Canvas.press(tile, down: true, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        if case .message = content, let index = messageActions.firstIndex(where: { $0.frame.contains(point) }) {
            pressAction(at: index)
        }
    }

    /// Presses a message button down. A place with no layer behind it is left alone.
    func pressAction(at index: Int) {
        guard actions.indices.contains(index), messageActions.indices.contains(index) else { return }
        pressedAction = index
        Canvas.press(actions[index], down: true, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let pressed, content.items.indices.contains(pressed), let tile = tiles[content.items[pressed].id] {
            Canvas.press(tile, down: false, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        defer { pressed = nil }
        if let index = pressedAction, actions.indices.contains(index) {
            Canvas.press(actions[index], down: false, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            pressedAction = nil
        }
        if case .message = content {
            if let hit = messageActions.first(where: { $0.frame.contains(point) }) { perform(hit.action) }
            return
        }
        let inContent = CGPoint(x: point.x, y: point.y + scroll)
        if let hit = answerHits.first(where: { $0.frame.contains(inContent) }) {
            let model = self.model
            pending = Task { @MainActor in
                if hit.accept { await model.acceptChallenge(id: hit.id) } else { await model.declineChallenge(id: hit.id) }
            }
            return
        }
        let items = content.items
        guard let pressed, pressed == grid.index(at: inContent), items.indices.contains(pressed), !grid.isRow(pressed)
        else { return }
        target = items[pressed].id
        apply()
        open(items[pressed])
    }

    func perform(_ action: RailAction) {
        let model = self.model
        switch action {
        case .signIn: pending = Task { @MainActor in await model.run(.signIn) }
        case .newGame: pending = Task { @MainActor in await model.run(.newGame) }
        case .tryAgain: pending = Task { @MainActor in await model.refresh() }
        case .showWatch: model.railView = .watch
        case .allGames: pending = Task { @MainActor in await model.run(.findFamousGame) }
        case .nextPuzzle: pending = RailOpen.nextPuzzle(model: model, openURL: openURL)
        case .allFinished: pending = Task { @MainActor in await model.run(.findGame) }
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard grid.scrolls else { return }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        let next = min(max(0, scroll - delta), grid.maxScroll)
        guard next != scroll else { return }
        scroll = next
        apply()
    }
}

/// A challenge on the Games page: the challenger, the terms, and Accept and Decline.
final class ChallengeRowLayer: QuietLayer {
    private let challenger = TextLayer()
    private let terms = TextLayer()
    private let accept = QuietLayer()
    private let decline = QuietLayer()
    private let acceptLabel = TextLayer()
    private let declineLabel = TextLayer()

    override init() {
        super.init()
        for layer in [challenger, terms, accept, decline] as [CALayer] { addSublayer(layer) }
        accept.addSublayer(acceptLabel)
        decline.addSublayer(declineLabel)
        for button in [accept, decline] {
            button.cornerRadius = 8
            button.cornerCurve = .continuous
        }
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(_ item: RailItem, frame: CGRect, scale: CGFloat) -> (accept: CGRect, decline: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.frame = frame
        let tokens = Canvas.tokens
        let mid = frame.height / 2
        let nameWidth = RailFonts.width(item.title, font: RailFonts.name)
        challenger.set(item.title, font: RailFonts.name, color: tokens.cg(.text), scale: scale)
        challenger.place(x: 0, centerY: mid, width: nameWidth)
        terms.set(item.secondLine, font: RailFonts.data, color: tokens.cg(.textFaint), scale: scale)
        terms.place(x: nameWidth + 12, centerY: mid, width: max(0, frame.width - nameWidth - 220))
        let acceptWidth = RailFonts.width("Accept", font: RailFonts.name) + 28
        let declineWidth = RailFonts.width("Decline", font: RailFonts.name) + 28
        let a = CGRect(x: frame.width - acceptWidth, y: mid - 16, width: acceptWidth, height: 32)
        let d = CGRect(x: a.minX - 8 - declineWidth, y: mid - 16, width: declineWidth, height: 32)
        accept.frame = a
        accept.backgroundColor = tokens.cg(.text)
        acceptLabel.set("Accept", font: RailFonts.name, color: tokens.cg(.bg), alignment: .center, scale: scale)
        acceptLabel.place(x: 0, centerY: 16, width: acceptWidth)
        decline.frame = d
        decline.borderWidth = 1
        decline.borderColor = tokens.cg(.hairlineActive)
        declineLabel.set("Decline", font: RailFonts.name, color: tokens.cg(.text), alignment: .center, scale: scale)
        declineLabel.place(x: 0, centerY: 16, width: declineWidth)
        return (a, d)
    }
}
