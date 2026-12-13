import AppKit
import Design

/// Moves, under its first line: the move list and the foot, filling the rectangle it is given. It has no card, shadow,
/// background or title of its own, because the sidebar's card is behind it. It reads the model and asks it to act, and
/// decides nothing itself.
final class RecordView: OverlayView {
    let model: AppModel
    var ink = OverlayInk() {
        didSet {
            guard ink != oldValue else { return }
            list.ink = ink
            foot.ink = ink
            withoutActions { separator.backgroundColor = ink.cg(.hairline) }
            placeFocusRing()
            needsDisplay = true
        }
    }

    let list = MoveListView(frame: .zero)
    let foot = RecordFootView(frame: .zero)
    private let focusRing = QuietShapeLayer()
    private var allowsFocus = false
    /// True while the move list holds the keyboard, which draws pli's ring round it.
    private(set) var hasKeyboardFocus = false
    private let separator = QuietLayer()
    private(set) var mode = RecordMode.none
    private(set) var headerLabel = ""
    private(set) var headerTitle = ""
    private var follower: ModelWatch?
    private var stepping: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        layer?.addSublayer(separator)
        layer?.addSublayer(focusRing)
        focusRing.isHidden = true
        clipsToBounds = true
        foot.clipsToBounds = true
        addSubview(list)
        addSubview(foot)
        list.onSelect = { [weak self] ply in self?.step(toPly: ply) }
        foot.onAction = { [weak self] kind in
            guard let model = self?.model else { return }
            if AppModel.askedFirst.contains(kind) { model.ask(kind) } else { Task { await model.perform(kind) } }
        }
        foot.onEvaluate = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.requestEvaluation() }
        }
        foot.onStopEvaluating = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.stopEvaluation() }
        }
        foot.onAnalyse = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.toggleAnalysis() }
        }
        foot.onPlayPause = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.watchPlayPause() }
        }
        foot.onSpeed = { [weak self] position in
            guard let model = self?.model else { return }
            Task { await model.setWatchSpeed(position) }
        }
        foot.onKeepGame = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.run(.keepGame) }
        }
        foot.onCopyGame = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.run(.copyGame) }
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Moves")
        withoutActions { separator.backgroundColor = ink.cg(.hairline) }
        follower = ModelWatch(
            read: { [model] in
                _ = model.surface
                _ = model.play
                _ = model.replay
                _ = model.puzzles.state
                _ = model.kept
            },
            onChange: { [weak self] in self?.refresh() })
        refresh()
    }

    isolated deinit { follower?.stop() }

    /// Places the view in a rectangle of its parent. The join step calls this with the panel's rectangle.
    func layOut(in rect: CGRect) {
        frame = rect
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    var currentPly: Int {
        switch model.surface {
        case .game: model.play?.ply ?? 0
        case .review, .watch: model.replay?.ply ?? 0
        case .puzzle: model.puzzles.state?.ply ?? 0
        case .overview: 0
        }
    }

    private var plyCount: Int {
        switch model.surface {
        case .game: model.play?.plyCount ?? 0
        case .review, .watch: model.replay?.plyCount ?? 0
        case .puzzle: model.puzzles.state?.plyCount ?? 0
        case .overview: 0
        }
    }

    func refresh() {
        var plan = RecordFootPlan.make(surface: model.surface, play: model.play, replay: model.replay)
        if plan.copiesGame { plan.keep = model.keepState }
        mode = plan.mode
        var rows: [MoveRow] = []
        switch model.surface {
        case .game:
            if let play = model.play {
                rows = play.moves
                headerLabel = play.isLocal ? "On this Mac" : "Play"
                headerTitle = Self.names(play.top, play.bottom)
            }
        case .review, .watch:
            if let replay = model.replay {
                rows = replay.moves
                headerLabel = replay.mode == .review ? "Review" : "Watch"
                headerTitle = Self.surnames(replay)
            }
        case .puzzle:
            rows = model.puzzles.state?.moves ?? []
            headerLabel = "Puzzle"
            headerTitle = ""
        case .overview:
            headerLabel = ""
            headerTitle = ""
        }
        list.emptyText = mode == .none ? "Open a game to see its moves." : "No moves yet. They appear here as the game is played."
        let triedFrom: Int? = { if case .game = model.surface { return model.play?.tried?.firstPly } else { return nil } }()
        list.update(rows: rows, currentPly: currentPly, triedFromPly: triedFrom ?? .max)
        foot.opponentName = model.surface == .overview ? nil : model.opponentName
        foot.apply(plan)
        needsLayout = true
        setAccessibilityValue(headerLabel.isEmpty ? nil : headerLabel + ", " + headerTitle)
    }

    /// Review shows the names the game was played under. A library title, and any title a PGN file wrote as
    /// "Surname, Forename", is cut to the surnames so it fits the sidebar.
    static func surnames(_ replay: ReplayState) -> String {
        replay.mode == .watch || replay.title.contains(",") ? RailBuilder.surnames(replay.title) : replay.title
    }

    static func names(_ a: StripState, _ b: StripState) -> String {
        let white = a.side == .white ? a : b
        let black = a.side == .white ? b : a
        return "\(white.name) v \(black.name)"
    }

    // MARK: Layout

    /// The foot never takes the whole of a short Moves: the list keeps this many rows.
    static let leastListRows: CGFloat = 1
    /// The foot gives up its hints before the list has fewer rows than this.
    static let easyListRows: CGFloat = 3

    override func layout() {
        super.layout()
        let width = bounds.width
        let room = max(0, bounds.height - Self.leastListRows * RecordMetrics.rowHeight)
        foot.isCompact = false
        foot.isCompact = foot.height(forWidth: width) > bounds.height - Self.easyListRows * RecordMetrics.rowHeight
        let footHeight = min(foot.height(forWidth: width), room)
        let footTop = bounds.height - footHeight
        foot.frame = CGRect(x: 0, y: footTop, width: width, height: footHeight)
        let rows = (max(0, footTop) / RecordMetrics.rowHeight).rounded(.down)
        list.frame = CGRect(x: 0, y: 0, width: width, height: rows * RecordMetrics.rowHeight)
        foot.layoutSubtreeIfNeeded()
        withoutActions {
            separator.frame = CGRect(
                x: RecordMetrics.footPad(width: width), y: footTop, width: max(0, width - 2 * RecordMetrics.footPad(width: width)), height: OverlayMetrics.hairline)
            separator.isHidden = mode == .none || (mode == .play && foot.plan.actions.isEmpty)
        }
        placeFocusRing()
    }

    // MARK: Stepping

    /// A click on a move steps there. A game in progress jumps in one change, so the pieces glide once, and a replay
    /// seeks straight to it; elsewhere the model steps one move at a time, or to either end. A second click cancels the
    /// first walk.
    func step(toPly target: Int) {
        guard target != currentPly else { return }
        let model = self.model
        if case .game = model.surface, model.play?.tried == nil { return model.showGame(atPly: target) }
        let previous = stepping
        previous?.cancel()
        stepping = Task { [weak self] in
            // The cancelled walk may still be inside one step, so the new one starts from where that leaves the board.
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            let from = self.currentPly
            let total = self.plyCount
            guard target != from else { return }
            switch model.surface {
            case .review, .watch:
                await model.seekReplay(toPly: min(target, total))
            default:
                if target == 0 {
                    await model.step(.start)
                } else if target >= total {
                    await model.step(.end)
                } else {
                    let direction: StepDirection = target > from ? .forward : .back
                    for _ in 0..<abs(target - from) {
                        guard !Task.isCancelled else { return }
                        await model.step(direction)
                    }
                }
            }
        }
    }

    override var acceptsFirstResponder: Bool { allowsFocus }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    /// Takes the keyboard for Tab, so the arrow keys step through the moves. A click on the card never takes it.
    @discardableResult
    func focusRecord() -> Bool {
        allowsFocus = true
        if window?.makeFirstResponder(self) == true { return true }
        allowsFocus = false
        return false
    }

    override func becomeFirstResponder() -> Bool {
        guard allowsFocus else { return false }
        hasKeyboardFocus = true
        placeFocusRing()
        return true
    }

    override func resignFirstResponder() -> Bool {
        allowsFocus = false
        hasKeyboardFocus = false
        placeFocusRing()
        return true
    }

    private func placeFocusRing() {
        withoutActions {
            let rect = list.frame.insetBy(dx: RailMetrics.rowInset, dy: StageMetrics.focusRingStroke)
            focusRing.frame = bounds
            focusRing.path = CGPath(
                roundedRect: rect, cornerWidth: RailMetrics.rowRadius, cornerHeight: RailMetrics.rowRadius, transform: nil)
            focusRing.fillColor = nil
            focusRing.strokeColor = ink.cg(.text)
            focusRing.lineWidth = StageMetrics.focusRingStroke
            focusRing.isHidden = !(hasKeyboardFocus && FocusVisibility.isVisible)
        }
    }

    override func keyDown(with event: NSEvent) {
        let model = self.model
        switch event.keyCode {
        case 49 where mode == .watch: Task { await model.run(.playPause) }
        case 123: Task { await model.run(.stepBack) }
        case 124: Task { await model.run(.stepForward) }
        case 126: Task { await model.run(.stepToStart) }
        case 125: Task { await model.run(.stepToEnd) }
        default: super.keyDown(with: event)
        }
    }
}

extension RecordView: FocusRingHost {
    func focusVisibilityChanged() { placeFocusRing() }
}
