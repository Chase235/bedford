import AppKit
import Board
import Design
import Observation
import QuartzCore
import Rules

/// The window's content: the board's area, with the sidebar's rectangle kept empty for the rail, and
/// the module's rectangle kept empty for the overview. It draws from the model alone, so it can be laid out in any
/// rectangle with no window and rendered to a still.
@MainActor
public final class StageView: NSView {
    public let model: AppModel
    public private(set) var geometry: StageGeometry
    private(set) var contentOrigin = CGPoint.zero

    /// Where the rail goes, and where the overview draws. Other views fill these. The stage places them and shows or
    /// hides them, and never touches what is inside.
    public let railContainer = StagePanel()
    public let overviewContainer = NSView()

    public let boardView: BoardView
    let dotGrid = DotGridView(frame: .zero)
    let leaveFocus = CanvasButton(style: .outline)
    var focusIsLaidOut = false
    var focusLineShows = false
    var clocksNeedArming = false
    let header: PageHeaderView
    let column: GameColumnView
    let coordinates = CoordinatesView(frame: .zero)
    let topStrip = StripView(frame: .zero)
    let bottomStrip = StripView(frame: .zero)
    let statusLine = StatusLineView(frame: .zero)
    let evaluationBar = EvaluationBarView(frame: .zero)
    /// pli's focus ring round the board, drawn only while Tab put the focus there.
    let boardRing = QuietShapeLayer()
    let rail: RailPanel
    /// Moves lives in the rail, and the code still calls it the record.
    var record: RecordView { rail.record }
    let overview: OverviewPanel
    let signedOut: SignedOutView
    let overlays: OverlayHost
    let settings: OverlaySettings
    var settingsWatch: ModelWatch?
    var lastSurface: Surface?
    var lastThemeKey: String?

    public private(set) var appearanceTokens: Design.Appearance = .graphite
    public var appearanceOverride: Design.Appearance? { didSet { applyAppearance() } }
    /// Reaches the sidebar too, so a stage told to cut never has rows gliding in its rail.
    public var reduceMotionOverride: Bool? { didSet { rail.reduceMotionOverride = reduceMotionOverride } }
    public var scaleOverride: CGFloat? { didSet { applyScale() } }

    /// The one-shot timer behind result delays, the clock and holds. Tests hand in their own.
    public var schedule: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> HoldGesture.Cancel =
        HoldGesture.systemTimer
    public var uptime: @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime }
    public var now: @MainActor () -> ContinuousClock.Instant = { .now } {
        didSet {
            topStrip.now = now
            bottomStrip.now = now
        }
    }

    var shownBoardID: String?
    var hadResult: [String: Bool] = [:]
    var reviewScheduled: Set<String> = []
    var pendingAsk: GameActionKind?
    var pendingStatus: (content: StatusLineView.Content, cancel: HoldGesture.Cancel)?
    var cancelClockTimer: HoldGesture.Cancel?
    var cancelReview: HoldGesture.Cancel?
    var overlayReturn: NSResponder?
    public internal(set) var overlayIsOpen = false
    public internal(set) var clockTimerArms = 0
    var hasClockTimer: Bool { cancelClockTimer != nil }
    /// False while the window is hidden or in the Dock, so the clocks stop ticking unseen. Showing again catches them up.
    public var windowShows = true {
        didSet {
            guard windowShows != oldValue else { return }
            if windowShows {
                refreshClocks()
            } else {
                cancelClockTimer?()
                cancelClockTimer = nil
            }
        }
    }
    public internal(set) var lastSyncPlayedMove = false
    var observing = false
    var hasSynced = false
    var focusPending = false
    /// Whether the status line stands on the player's row, which is the common case.
    var statusInline = false
    var travelRun: TravelRun?
    var tileHint: String?
    var travelTokens = 0
    var statusBeforeDrop: (content: StatusLineView.Content, hidden: Bool)?

    public convenience init(model: AppModel, frame: CGRect = CGRect(origin: .zero, size: StageLayout.minimumContentSize)) {
        self.init(model: model, frame: frame, settings: OverlaySettings())
    }

    init(model: AppModel, frame: CGRect, settings: OverlaySettings) {
        self.model = model
        self.settings = settings
        geometry = StageLayout.make(content: frame.size)
        boardView = BoardView(model: BoardModel(position: .start))
        rail = RailPanel(model: model)
        overview = OverviewPanel(model: model)
        signedOut = SignedOutView(model: model)
        overlays = OverlayHost(model: model, settings: settings)
        header = PageHeaderView(model: model)
        column = GameColumnView(model: model)
        super.init(frame: frame)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
        addSubview(dotGrid)
        for item in [coordinates, topStrip, bottomStrip, statusLine] as [NSView] { addSubview(item) }
        addSubview(boardView, positioned: .above, relativeTo: coordinates)
        addSubview(evaluationBar)
        for item in [overviewContainer, header, column, railContainer] { addSubview(item) }
        column.host(rail.record)
        column.isHidden = true
        railContainer.addSubview(rail)
        overviewContainer.addSubview(overview)
        overviewContainer.addSubview(signedOut)
        installFocus()
        addSubview(overlays)
        layer?.addSublayer(boardRing)
        boardRing.isHidden = true
        signedOut.isHidden = true
        overlays.onOpen = { [weak self] in self?.overlayWillOpen() }
        overlays.opensInline = { [weak self] kind in
            guard let self else { return false }
            switch kind {
            case .chat: return column.open(.chat)
            case .note: return column.open(.note)
            case .opponent: return column.open(.opponent)
            default: return false
            }
        }
        overlays.onClose = { [weak self] in self?.overlayDidClose() }
        settingsWatch = ModelWatch(
            read: { [settings] in
                _ = settings.appearancePin
                _ = settings.legalMarksShown
                _ = settings.checkStyle
            },
            onChange: { [weak self] in self?.applyPin() })
        boardView.legalMarksShown = settings.legalMarksShown
        boardView.checkStyle = settings.checkStyle
        boardView.onCheckMark = { [weak self] mark in self?.coordinates.mark(mark) }
        railContainer.isHidden = true
        overviewContainer.isHidden = true
        boardView.delegate = self
        installTravel()
        boardView.drivesItself = true
        boardView.isHidden = true
        statusLine.onAction = { [weak self] id in self?.statusAction(id) }
        statusLine.makeGesture = { [weak self] seconds in
            guard let self else { return HoldGesture(duration: seconds) }
            return HoldGesture(duration: seconds, now: self.uptime, schedule: self.schedule)
        }
        topStrip.now = now
        bottomStrip.now = now
        applyAppearance()
        layOut(in: frame)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }

    /// Lays the stage out in a rectangle, with no window needed.
    public func layOut(in rect: CGRect) {
        frame = rect
        relayout()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    public override func layout() {
        super.layout()
        if contentArea.origin != contentOrigin { relayout() }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyScale()
        if window != nil { startObserving() }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyScale()
    }

    /// A window keeps clear of its title bar, as pli's canvas does. A view with no window uses all of its bounds.
    private var contentArea: CGRect {
        guard window != nil else { return bounds }
        let inset = safeAreaInsets
        return CGRect(
            x: bounds.minX + inset.left, y: bounds.minY + inset.top,
            width: max(0, bounds.width - inset.left - inset.right), height: max(0, bounds.height - inset.top - inset.bottom))
    }

    var scale: CGFloat { scaleOverride ?? window?.backingScaleFactor ?? 2 }

    var reduceMotion: Bool { reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func relayout() {
        landTravel()
        let area = contentArea
        geometry = focusIsLaidOut ? StageLayout.focus(content: area.size) : StageLayout.make(content: area.size)
        contentOrigin = area.origin
        let g = geometry
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let origin = contentOrigin
        func moved(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: origin.x, dy: origin.y) }
        dotGrid.frame = bounds
        coordinates.frame = moved(g.module)
        coordinates.square = g.square
        boardView.frame = moved(g.board)
        evaluationBar.frame = moved(g.evaluationBar)
        placeBoardRing()
        topStrip.frame = moved(g.topStrip)
        placeLeaveFocus(in: area)
        placeStatusLine()
        header.frame = moved(g.header)
        column.frame = moved(g.column)
        overviewContainer.frame = moved(g.pageBody)
        railContainer.frame = moved(g.rail)
        let local = CGRect(origin: .zero, size: g.pageBody.size)
        overview.place(in: local)
        signedOut.layOut(in: local)
        rail.place(in: CGRect(origin: .zero, size: g.rail.size))
        overlays.layOut(in: bounds)
        CATransaction.commit()
        if hasSynced { refreshColors() }
        wireKeyLoop()
    }

    private func placeBoardRing() {
        let outset = StageMetrics.focusRingOutset + StageMetrics.focusRingStroke
        let rect = boardView.frame.insetBy(dx: -outset, dy: -outset)
        boardRing.frame = bounds
        boardRing.path = CGPath(
            roundedRect: rect, cornerWidth: Metrics.cardRadius + outset, cornerHeight: Metrics.cardRadius + outset, transform: nil)
        boardRing.fillColor = nil
        boardRing.strokeColor = appearanceTokens.colors.cg(.text)
        boardRing.lineWidth = StageMetrics.focusRingStroke
    }

    func applyAppearance() {
        appearanceTokens = .graphite
        window?.backgroundColor = backgroundColor
        refreshColors()
    }

    func applyPin() {
        boardView.legalMarksShown = settings.legalMarksShown
        boardView.checkStyle = settings.checkStyle
    }

    func applyScale() {
        refreshColors()
    }

    var backgroundColor: NSColor {
        let bg = appearanceTokens.colors.bg
        return NSColor(srgbRed: CGFloat(bg.red) / 255, green: CGFloat(bg.green) / 255, blue: CGFloat(bg.blue) / 255, alpha: 1)
    }

    public override func updateLayer() {
        layer?.backgroundColor = appearanceTokens.colors.cg(.bg)
    }

    public override var wantsUpdateLayer: Bool { true }

    func refreshColors() {
        let tokens = appearanceTokens
        let scale = scale
        layer?.backgroundColor = tokens.colors.cg(.bg)
        placeBoardRing()
        boardView.palette = tokens
        boardView.scaleOverride = scaleOverride
        dotGrid.scale = scale
        header.scale = scale
        header.reduceMotion = reduceMotion
        leaveFocus.scale = scale
        leaveFocus.reduceMotion = reduceMotion
        column.scale = scale
        column.reduceMotion = reduceMotion
        for strip in [topStrip, bottomStrip] {
            strip.appearanceTokens = tokens
            strip.scale = scale
        }
        coordinates.appearanceTokens = tokens
        evaluationBar.appearanceTokens = tokens
        evaluationBar.reduceMotion = reduceMotion
        coordinates.scale = scale
        statusLine.appearanceTokens = tokens
        statusLine.scale = scale
        let ink = OverlayInk(tokens)
        signedOut.ink = ink
        overlays.ink = ink
        for panel in [rail] {
            panel.appearanceOverride = tokens
            panel.scaleOverride = scaleOverride
        }
        overview.appearanceOverride = tokens
        overview.scaleOverride = scaleOverride
        for button in statusLine.buttons { button.appearanceTokens = tokens }
    }

    // MARK: Observing the model

    func startObserving() {
        guard !observing else { return }
        observing = true
        track()
    }

    private func track() {
        withObservationTracking {
            sync()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observing else { return }
                self.track()
            }
        }
    }

    public func stopObserving() { observing = false }

    isolated deinit {
        cancelClockTimer?()
        cancelReview?()
        pendingStatus?.cancel()
    }
}

/// A rectangle in the left margin, for the rail. It slides in from its edge on the relayout spring and out on
/// the exit spring, and cuts under Reduce Motion.
@MainActor
public final class StagePanel: NSView {
    /// True from the moment the panel is asked to show until the moment it is asked to hide.
    public private(set) var isShown = false

    public init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }

    public func set(shown: Bool, animated: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        layer?.removeAllAnimations()
        let slide = -StageMetrics.panelSlide
        guard animated, let layer else {
            isHidden = !shown
            return
        }
        let spring = shown ? Motion.relayout : Motion.exit
        func animation(_ path: String, from: CGFloat, to: CGFloat) -> CASpringAnimation {
            let move = CASpringAnimation(perceptualDuration: spring.perceptualDuration, bounce: 0)
            move.keyPath = path
            move.fromValue = from
            move.toValue = to
            move.duration = move.settlingDuration
            return move
        }
        let group = CAAnimationGroup()
        group.animations = [
            animation("transform.translation.x", from: shown ? slide : 0, to: shown ? 0 : slide),
            animation("opacity", from: shown ? 0 : 1, to: shown ? 1 : 0),
        ]
        group.duration = group.animations?.map(\.duration).max() ?? 0
        if shown {
            isHidden = false
            layer.add(group, forKey: "panel")
        } else {
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.isShown else { return }
                    self.isHidden = true
                    self.layer?.removeAnimation(forKey: "panel")
                }
            }
            group.isRemovedOnCompletion = false
            group.fillMode = .forwards
            layer.add(group, forKey: "panel")
            CATransaction.commit()
        }
    }
}

extension Spring {
    var perceptualDuration: TimeInterval {
        switch self {
        case .perceptual(let duration, _): duration
        case .physical: Motion.relayout.perceptualDuration
        }
    }
}
