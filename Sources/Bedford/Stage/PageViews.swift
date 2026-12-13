import AppKit
import Design
import QuartzCore

/// Across the top of the page: where you are in the display face, the page's chips, the search field that opens the
/// palette, and while a board is open its theme swatches and the turn button.
@MainActor
final class PageHeaderView: NSView {
    let model: AppModel
    let chips = ChipBar(frame: .zero)
    let swatches = ThemeSwatches(frame: .zero)
    let turn = CanvasButton(style: .plain)
    let focus = CanvasButton(style: .plain)
    let search = CanvasButton(style: .field)
    private let titleLayer = TextLayer()
    private let metaLayer = TextLayer()
    private var shownKey: String?
    private var focusWidth: CGFloat = 32
    var scale: CGFloat = 2 { didSet { if scale != oldValue { update() } } }
    var reduceMotion = false {
        didSet {
            chips.reduceMotion = reduceMotion
            swatches.reduceMotion = reduceMotion
            turn.reduceMotion = reduceMotion
            focus.reduceMotion = reduceMotion
            search.reduceMotion = reduceMotion
        }
    }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(titleLayer)
        layer?.addSublayer(metaLayer)
        for view in [chips, swatches, turn, focus, search] as [NSView] { addSubview(view) }
        search.set(icon: .magnifyingGlass, title: "Search commands", key: CommandID.palette.shortcut?.display)
        search.onPress = { [weak model] in Task { @MainActor in await model?.run(.palette) } }
        turn.set(icon: .arrowsDownUp, title: nil, tip: "Turn the board round, " + (CommandID.flipBoard.shortcut?.display ?? ""))
        turn.onPress = { [weak model] in model?.flipBoard() }
        focus.onPress = { [weak model] in model?.toggleFocus() }
        swatches.onChoose = { [weak model] theme in model?.setBoardTheme(theme) }
        chips.onSelect = { [weak self] index in self?.choose(index) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private var showsBoard: Bool { model.surface != .overview }

    private func choose(_ index: Int) {
        switch model.railView {
        case .games: if GamesChip.allCases.indices.contains(index) { model.gamesChip = GamesChip.allCases[index] }
        case .watch: if WatchChip.allCases.indices.contains(index) { model.watchChip = WatchChip.allCases[index] }
        case .puzzles, .journeys: break
        }
    }

    private var title: String {
        switch model.surface {
        case .overview:
            switch model.railView {
            case .games: "Games"
            case .watch: "Watch"
            case .puzzles: "Puzzles"
            case .journeys: model.journeys.focus.flatMap { JourneyDesk.journey($0)?.name } ?? "Journeys"
            }
        case .game(let id), .review(let id):
            model.opponentName ?? model.rows.first { $0.id == id }?.opponent ?? "Game"
        case .watch(let id):
            model.library.first { $0.id == id }.map { RailBuilder.surnames($0.title) } ?? "Watch"
        case .puzzle:
            model.lessonTitle ?? "Puzzles"
        }
    }

    private var meta: String? {
        switch model.surface {
        case .game: model.gameTerms
        case .review(let id): model.rows.first { $0.id == id }?.words
        case .watch(let id): model.library.first { $0.id == id }?.year.map(String.init)
        case .puzzle: model.lessonMeta
        case .overview: model.journeysMeta
        default: nil
        }
    }

    private var chipList: [ChipBar.Chip] {
        guard model.surface == .overview else { return [] }
        switch model.railView {
        case .games:
            guard model.isSignedIn else { return [] }
            let rows = model.rows
            func count(_ group: RowGroup) -> String? {
                let n = rows.filter { $0.group == group }.count
                return n == 0 ? nil : String(n)
            }
            let active = rows.filter { $0.group != .finished }.count
            return GamesChip.allCases.map { chip in
                switch chip {
                case .all: ChipBar.Chip(title: chip.title, count: active == 0 ? nil : String(active))
                case .yourMove: ChipBar.Chip(title: chip.title, count: count(.yourMove))
                case .waiting: ChipBar.Chip(title: chip.title, count: count(.waiting))
                case .challenges: ChipBar.Chip(title: chip.title, count: count(.challenges))
                case .finished: ChipBar.Chip(title: chip.title, count: nil)
                }
            }
        case .watch:
            let kept = model.kept.count
            return WatchChip.allCases.map { chip in
                switch chip {
                case .thisMonth: ChipBar.Chip(title: chip.title, count: String(model.shelf.count))
                case .kept: ChipBar.Chip(title: chip.title, count: kept == 0 ? nil : String(kept))
                case .allGames: ChipBar.Chip(title: chip.title, count: String(model.library.count))
                }
            }
        case .puzzles, .journeys:
            return []
        }
    }

    func update() {
        let tokens = Canvas.tokens
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let name = title
        let width = RailFonts.width(name, font: Canvas.title)
        titleLayer.set(name, font: Canvas.title, color: tokens.cg(.text), scale: scale)
        titleLayer.place(x: 0, centerY: 34, width: min(width, max(0, bounds.width - 484 - focusWidth)))
        metaLayer.isHidden = meta == nil
        if let meta {
            metaLayer.set(meta, font: RailFonts.data, color: tokens.cg(.textFaint), scale: scale)
            metaLayer.place(x: width + 12, centerY: 38, width: RailFonts.width(meta, font: RailFonts.data))
        }
        CATransaction.commit()
        let list = chipList
        chips.isHidden = list.isEmpty
        chips.scale = scale
        chips.chips = list
        switch model.railView {
        case .games: chips.selected = GamesChip.allCases.firstIndex(of: model.gamesChip) ?? 0
        case .watch: chips.selected = WatchChip.allCases.firstIndex(of: model.watchChip) ?? 0
        case .puzzles, .journeys: break
        }
        swatches.isHidden = !showsBoard
        turn.isHidden = !showsBoard
        focus.isHidden = !showsBoard
        let key = model.boardThemeKey
        swatches.glides = key == shownKey
        swatches.theme = model.currentBoardTheme
        swatches.glides = true
        shownKey = key
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let searchWidth: CGFloat = 264
        search.frame = CGRect(x: bounds.width - searchWidth, y: 18, width: searchWidth, height: 32)
        let size = ThemeSwatches.size
        swatches.frame = CGRect(x: search.frame.minX - 16 - size.width, y: 16, width: size.width, height: size.height)
        turn.frame = CGRect(x: swatches.frame.minX - 8 - 32, y: 18, width: 32, height: 32)
        // A narrow window keeps the icon and drops the words, so the game's title has room.
        let named = bounds.width >= 860
        focus.set(
            icon: .arrowsOut, title: named ? CommandID.focus.title : nil,
            tip: CommandID.focus.title + ", " + (CommandID.focus.shortcut?.display ?? ""))
        focusWidth = ceil(focus.fittingWidth)
        focus.frame = CGRect(x: turn.frame.minX - 4 - focusWidth, y: 18, width: focusWidth, height: 32)
        chips.frame = CGRect(x: -Canvas.chipPad, y: 56, width: max(chips.fittingWidth, 10), height: Canvas.chipHeight)
    }
}

/// The container beside the board. Its chips choose what it holds: Moves (the move list and its foot), Chat, Note and
/// the opponent, each drawn inside the container. A new board starts on Moves.
@MainActor
final class GameColumnView: NSView {
    enum Page: CaseIterable {
        case moves, chat, note, opponent

        var title: String {
            switch self {
            case .moves: "Moves"
            case .chat: "Chat"
            case .note: "Note"
            case .opponent: "Opponent"
            }
        }
    }

    let model: AppModel
    let chips = ChipBar(frame: .zero)
    private let chrome = ContainerLayer()
    private(set) var record: RecordView?
    private(set) var pages: [Page] = [.moves]
    private(set) var page: Page = .moves
    private(set) var inline: (any OverlayCard)?
    private var shownKey: String?
    var scale: CGFloat = 2 { didSet { chips.scale = scale } }
    var reduceMotion = false { didSet { chips.reduceMotion = reduceMotion } }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(chrome)
        addSubview(chips)
        chips.onSelect = { [weak self] index in
            guard let self, pages.indices.contains(index) else { return }
            show(pages[index], focus: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func host(_ record: RecordView) {
        self.record = record
        record.removeFromSuperview()
        addSubview(record)
        record.ink = OverlayInk(.graphite)
        needsLayout = true
    }

    var focusStops: [NSView] { chips.isHidden ? [] : [chips] }

    /// Opens a page the menu or the palette asked for. False when the page is not offered for this game.
    func open(_ wanted: Page) -> Bool {
        guard !isHidden, pages.contains(wanted) else { return false }
        show(wanted, focus: true)
        return true
    }

    /// A note typed and not yet kept is kept as its page closes, unless the game has changed under it: the model would
    /// file it under the new game.
    private func show(_ next: Page, focus: Bool, keepsNote: Bool = true) {
        page = next
        if let index = pages.firstIndex(of: next) { chips.selected = index }
        if keepsNote { (inline as? WordsCard)?.keepChangedNote() }
        (inline as? NSView)?.removeFromSuperview()
        inline = nil
        record?.isHidden = next != .moves
        if next != .moves {
            let card: any OverlayCard = switch next {
            case .chat: WordsCard(model: model, mode: .chat)
            case .note: WordsCard(model: model, mode: .note)
            default: OpponentCard(model: model)
            }
            (card as? OverlayCardView)?.embedded = true
            card.ink = OverlayInk(.graphite)
            card.onClose = { [weak self] in self?.show(.moves, focus: true) }
            addSubview(card)
            inline = card
            card.opened()
            if focus, let window { window.makeFirstResponder(card.openingFocus ?? card) }
        } else if focus, let record, let window {
            window.makeFirstResponder(record)
        }
        needsLayout = true
    }

    func update() {
        let key = model.boardThemeKey
        var offered: [Page] = [.moves]
        if model.isAvailable(.chat) { offered.append(.chat) }
        if model.isAvailable(.gameNote) { offered.append(.note) }
        if model.isAvailable(.aboutOpponent) { offered.append(.opponent) }
        if offered != pages {
            pages = offered
            chips.chips = offered.map { ChipBar.Chip(title: $0.title) }
        }
        if key != shownKey || !pages.contains(page) {
            let sameGame = key == shownKey
            shownKey = key
            if page != .moves || inline != nil { show(.moves, focus: false, keepsNote: sameGame) }
            chips.selected = 0
        }
        chips.isHidden = puzzle
        needsLayout = true
    }

    private var puzzle: Bool { if case .puzzle = model.surface { true } else { false } }

    override func layout() {
        super.layout()
        if puzzle {
            chrome.update(frame: bounds, title: "Puzzle", hint: RailBuilder.puzzleSection(model).items.first?.secondLine, scale: scale)
        } else {
            chrome.update(frame: bounds, title: nil, scale: scale)
            chrome.showsHeader = true
        }
        chips.frame = CGRect(x: 8, y: 8, width: max(chips.fittingWidth, 10), height: Canvas.chipHeight)
        let body = CGRect(x: 0, y: Canvas.containerHeader + 8, width: bounds.width, height: max(0, bounds.height - Canvas.containerHeader - 16))
        record?.layOut(in: body)
        if let card = inline {
            card.place(in: CGSize(width: body.width + 2 * Metrics.inset, height: body.height))
            card.frame.origin = CGPoint(x: 0, y: body.minY + 8)
        }
    }
}
