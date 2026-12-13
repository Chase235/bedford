import AppKit
import Design
import QuartzCore
import Rules

struct Selection {
    var square: Square
    var node: PieceNode
    var legal: Set<Square>
    var aliases: [Square: Square]
}

struct Press {
    var node: PieceNode
    var from: Square
    var down: CGPoint
    var wasSelected: Bool
    var legal: Set<Square>
    var aliases: [Square: Square]
    var dragging = false
    var samples: [(t: Double, p: CGPoint)] = []
    var fromPlaced: Move?
}

struct Promotion {
    var from: Square
    var to: Square
    var node: PieceNode
    var dragged: Bool
    var click: Bool
    var cells: [(rect: CGRect, kind: PieceKind)]
}

/// A move the player made that the model has not yet confirmed: a real-time move sent on release.
struct SentMove {
    var move: Move
    var base: PositionKey
    var after: PositionKey?
    var landed = false
}

struct Shown {
    var lastMove: Move?
    var check: Square?
    var plates: [ResultPlate]

    init(_ model: BoardModel) {
        lastMove = model.lastMove
        check = model.checkSquare
        plates = model.resultPlates
    }
}

struct Scheduled {
    var id: Int
    var due: Double
    var keep: Bool
    var run: @MainActor () -> Void
}

struct Tween {
    var start: Double
    var duration: Double
    var curve: Bezier?
    var response: SpringResponse?
    var update: @MainActor (Double) -> Void
    var done: (@MainActor () -> Void)?
}

/// The board: pieces, input, motion, marks, sound and haptics. It never opens a game and never talks to a server.
@MainActor
public final class BoardView: NSView {
    public weak var delegate: BoardDelegate?
    public var palette: Design.Appearance = .graphite { didSet { restage() } }
    public var theme: BoardTheme = .green { didSet { if theme != oldValue { themeChanged(from: oldValue, animated: themeGlides) } } }
    /// Off while the board changes games, so only a new choice for the same board washes across it.
    public var themeGlides = true
    /// False while analysis looks at the final position, so a held mate lets go.
    public var mateShown = true { didSet { if mateShown != oldValue { holdMate(animated: true) } } }
    public var pieceSet: PieceSet = .bedford { didSet { if pieceSet != oldValue { restage() } } }
    public var checkStyle: CheckStyle = .line { didSet { if checkStyle != oldValue { checkStyleChanged(from: oldValue) } } }
    /// The matte is drawn outside the board, so the board tells its host when to flash it, hold it, or let it go.
    public var onCheckMark: ((CheckMark) -> Void)?
    public var soundMuted = false { didSet { soundBoard?.isMuted = soundMuted } }
    public var legalMarksShown = true { didSet { refreshMarks() } }
    /// Nil follows the system. Tests and tools set it.
    public var reduceMotionOverride: Bool?
    public var increaseContrastOverride: Bool? { didSet { restage() } }
    public var scaleOverride: CGFloat? { didSet { restage() } }
    /// False hands the clock to the caller: nothing runs until `advance(by:)`.
    public var drivesItself = true

    public internal(set) var model: BoardModel
    public internal(set) var arrows: [BoardArrow] = []
    public internal(set) var markedSquares: Set<Square> = []

    let stage = Stage()
    var soundBoard: SoundBoard?
    /// Nil builds the sounds off the main thread once the view has a window. Tests hand in a board of their own.
    let soundFactory: (@MainActor () -> SoundBoard)?
    var geometry = BoardGeometry(q: 0, orientation: .white)
    var scale: CGFloat = 2
    var boardPalette = BoardPalette(.graphite)
    var sprites: SpriteSet?
    var heldSprites: SpriteSet?
    var requestedSprites: SpriteRequest?
    /// Tests wait on the render that runs off the main thread through these, not on a clock.
    var spritesArrived: (@MainActor () -> Void)?
    var soundArrived: (@MainActor () -> Void)?
    var spriteGeneration = 0
    var piecesFadeOnArrival = false
    var pulsingMate: PositionKey?
    var mateHoldKey: PositionKey?

    var nodes: [Square: PieceNode] = [:] { didSet { nodeCache = nil } }
    var exiting: [PieceNode] = [] { didSet { nodeCache = nil } }
    var nodeCache: [PieceNode]?
    var shown: Shown
    var sent: SentMove?
    var stashedPlaced: Move?
    /// The model as the app gave it, kept while the board lets the other side move in a tried line.
    var beforeTriedSide: BoardModel?

    var selection: Selection?
    var press: Press?
    var promotion: Promotion?
    var landing: Square?
    var cursor: Square? { didSet { if cursor == nil { steering = false } } }
    /// True from the first Option-arrow until the pointer is used or Escape. Only then does the cursor draw as a frame.
    var steering = false
    var rightDown: Square?
    /// The clock at the last landing, held for `resultBeat` and then dropped. A result with no landing before it has no beat.
    var lastLanding: Double?
    var lastArrival: Double?
    var landingToken = 0
    var hiddenSettleQueued = false
    var soundPreparing = false
    /// Where the sounds come from. Tests hand in a bank that is already rendered.
    var soundBankProvider: @Sendable () -> SoundBank = { SoundBank.shared }
    var windowObservers: [any NSObjectProtocol] = []
    var elements: [Square: BoardSquareElement] = [:]
    var resultLocked = false
    var typedStyle = false

    var clock = 0.0
    var scheduled: [Scheduled] = []
    var tweens: [Tween] = []
    var nextId = 1

    var link: (any FrameLink)?
    /// Tests hand in a stand-in for the display link. Nil uses the system's.
    var linkFactory: (@MainActor (BoardView) -> (any FrameLink)?)?
    /// Tests stand in for the window's occlusion state.
    var windowVisibleOverride: Bool?
    /// Seconds from any fixed point, for the skip window. Tests own it.
    var timeSource: @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime }
    var wakeTimer: Timer?
    var lastStamp: CFTimeInterval = 0
    /// Counters for tests: how often the display link started, how many frames it stepped, how many contacts fired.
    public internal(set) var displayLinkStarts = 0
    public internal(set) var framesStepped = 0
    public internal(set) var contactCount = 0
    public internal(set) var unseenCount = 0
    /// The position an unseen move lands on, while the board holds the one before it.
    public var unseenTarget: BoardModel?
    var accessibilityObserver: (any NSObjectProtocol)?
    var legalLabelled: Set<Square> = []
    public internal(set) var lastAnnouncement: String?

    public convenience init(model: BoardModel) {
        self.init(model: model, soundFactory: nil)
    }

    init(model: BoardModel, soundFactory: (@MainActor () -> SoundBoard)?) {
        self.model = model
        self.soundFactory = soundFactory
        shown = Shown(model)
        super.init(frame: .zero)
        layer = stage.rootLayer
        wantsLayer = true
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restage() } }
    }

    public required init?(coder: NSCoder) {
        fatalError("BoardView is built in code")
    }

    isolated deinit {
        link?.invalidate()
        wakeTimer?.invalidate()
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: Layout

    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var isOpaque: Bool { false }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        assertWholeSquares()
        restage()
    }

    public override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        assertWholeSquares()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        restage()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers = []
        if let window {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification] {
                windowObservers.append(
                    NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.updateDriver() }
                    })
            }
            prepareSound()
        }
        restage()
    }

    func assertWholeSquares() {
        assert(
            bounds.width == bounds.height && bounds.width.truncatingRemainder(dividingBy: 8) == 0
                && frame.origin.x == frame.origin.x.rounded() && frame.origin.y == frame.origin.y.rounded(),
            "The board is a whole multiple of 8 points square at a whole-point origin")
    }

    /// The square, in points, and where each square sits in this view's own coordinates (y up).
    public var squareSize: CGFloat { geometry.q }

    public func squareFrame(_ square: Square) -> CGRect {
        let r = geometry.rect(square)
        return CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
    }

    public func square(at point: CGPoint) -> Square? {
        geometry.square(at: CGPoint(x: point.x, y: bounds.height - point.y))
    }

    /// The file shown in each column, left to right, as the coordinates under the board read.
    public var filesLeftToRight: [Int] { (0..<8).map { geometry.square(column: $0, row: 0)?.file ?? $0 } }

    /// The rank shown in each row, top to bottom, as the coordinates beside the board read.
    public var ranksTopToBottom: [Int] { (0..<8).map { geometry.square(column: 0, row: $0)?.rank ?? $0 } }

    var reduceMotion: Bool { reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var increaseContrast: Bool {
        increaseContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    var env: RenderEnv { RenderEnv(q: geometry.q, height: stage.side, reduce: reduceMotion) }

    func boardPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: bounds.height - p.y) }

    func restage() {
        let q = (bounds.width / 8).rounded(.down)
        guard q > 0 else { return }
        scale = scaleOverride ?? window?.backingScaleFactor ?? 2
        geometry = BoardGeometry(q: q, orientation: model.orientation)
        boardPalette = BoardPalette(palette, theme: theme, increasedContrast: increaseContrast)
        stage.configure(geometry: geometry, scale: scale, palette: boardPalette)
        for (square, node) in nodes { node.cutTo(foot(square)) }
        for (square, node) in nodes { node.row = geometry.row(square) }
        stage.drawPlates(shown.plates)
        restoreMateHold()
        requestSprites()
        refreshMarks()
        renderAll()
        updateDriver()
    }

    func foot(_ square: Square) -> CGPoint {
        let c = geometry.center(square)
        return CGPoint(x: (c.x * scale).rounded() / scale, y: (c.y * scale).rounded() / scale)
    }

    /// Every node on screen, kept in an array that only changes when a node comes or goes.
    var allNodes: [PieceNode] {
        if let nodeCache { return nodeCache }
        let all = Array(nodes.values) + exiting
        nodeCache = all
        return all
    }

    func renderAll() {
        let e = env
        for node in allNodes { node.render(e) }
    }

    // MARK: Sprites

    func requestSprites() {
        guard geometry.q > 0 else { return }
        let request = SpriteRequest(
            square: Double(geometry.q), scale: Double(scale), increasedContrast: increaseContrast, theme: theme, pieceSet: pieceSet)
        guard request != requestedSprites else { return }
        requestedSprites = request
        spriteGeneration += 1
        let generation = spriteGeneration
        Task.detached(priority: .userInitiated) { [weak self] in
            let set = PieceLab.render(request)
            await MainActor.run { self?.receive(set, generation: generation) }
            let held = PieceLab.render(request.lifted)
            await MainActor.run { self?.receiveHeld(held, generation: generation) }
        }
    }

    /// Renders the sprites on the calling thread. For tools and tests, which cannot wait for the launch render.
    public func loadSpritesNow() {
        guard geometry.q > 0 else { return }
        let request = SpriteRequest(
            square: Double(geometry.q), scale: Double(scale), increasedContrast: increaseContrast, theme: theme, pieceSet: pieceSet)
        requestedSprites = request
        spriteGeneration += 1
        receive(PieceLab.renderShared(request), generation: spriteGeneration)
        receiveHeld(PieceLab.renderShared(request.lifted), generation: spriteGeneration)
    }

    func receive(_ set: SpriteSet, generation: Int) {
        guard generation == spriteGeneration else { return }
        sprites = set
        heldSprites = nil
        for node in allNodes { node.setHeldSprites(nil) }
        fadePiecesIn()
        for node in allNodes { node.setSprites(set, scale: scale) }
        renderAll()
        if let promotion { rebuildPicker(promotion) }
        spritesArrived?()
    }

    func receiveHeld(_ set: SpriteSet, generation: Int) {
        guard generation == spriteGeneration else { return }
        heldSprites = set
        for node in allNodes { node.setHeldSprites(set) }
        renderAll()
    }

    // MARK: Pieces

    func makeNode(_ piece: Piece, at square: Square) -> PieceNode {
        let node = PieceNode(kind: piece.kind, side: piece.side, at: foot(square))
        node.row = geometry.row(square)
        node.attach(pieces: stage.piecesLayer, shadows: stage.shadowsLayer)
        if let sprites { node.setSprites(sprites, scale: scale) }
        node.setHeldSprites(heldSprites)
        return node
    }

    func setKind(_ node: PieceNode, _ kind: PieceKind) {
        node.kind = kind
        if let sprites { node.setSprites(sprites, scale: scale) }
        node.setHeldSprites(heldSprites)
    }

    func square(of node: PieceNode) -> Square? { nodes.first { $0.value === node }?.key }

    /// The pieces the board stands on screen: the model's position with the one move in the air laid over it.
    func effectivePieces(_ model: BoardModel) -> [Square: Piece] {
        let pieces = model.position.pieces
        guard let move = model.placedMove ?? model.premove ?? sent?.move else { return pieces }
        return Self.overlay(pieces, move, in: model.position)
    }

    static func overlay(_ pieces: [Square: Piece], _ move: Move, in position: Position) -> [Square: Piece] {
        guard let piece = pieces[move.from] else { return pieces }
        var result = pieces
        result[move.from] = nil
        if let taken = position.capturedSquare(for: move) { result[taken] = nil }
        if let rook = position.castlingRookMove(for: move), let r = result[rook.from] {
            result[rook.from] = nil
            result[rook.to] = r
        }
        result[move.to] = Piece(kind: move.promotion ?? piece.kind, side: piece.side)
        return result
    }

    /// Makes the nodes match `target`. Held nodes keep the hand's position. Under `animated` a piece that has to
    /// change square goes on `home`, and a piece with no square left exits.
    func syncPieces(to target: [Square: Piece], animated: Bool, spec: SpringSpec = .home) {
        var open: [Square: Piece] = [:]
        for (square, piece) in target {
            if let node = nodes[square], node.kind == piece.kind, node.side == piece.side { continue }
            open[square] = piece
        }
        var loose: [(square: Square, node: PieceNode)] = []
        for (square, node) in nodes where !(target[square].map { $0.kind == node.kind && $0.side == node.side } ?? false) {
            loose.append((square, node))
        }
        for (square, _) in loose { nodes[square] = nil }
        var leftovers: [PieceNode] = []
        for (_, node) in loose.sorted(by: { $0.square.name < $1.square.name }) {
            let candidates = open.filter { $0.value.kind == node.kind && $0.value.side == node.side }
            let best = candidates.min {
                hypot(foot($0.key).x - node.px.x, foot($0.key).y - node.py.x)
                    < hypot(foot($1.key).x - node.px.x, foot($1.key).y - node.py.x)
            }
            guard let best else {
                leftovers.append(node)
                continue
            }
            open[best.key] = nil
            nodes[best.key] = node
            node.row = geometry.row(best.key)
            node.victim = nil
            node.onContact = nil
            if node.held { continue }
            if animated {
                node.lift.target = 0
                travel(node, to: foot(best.key), spec: spec)
            } else {
                node.cutTo(foot(best.key))
                node.lift.cut(to: 0)
            }
        }
        for node in leftovers {
            if animated {
                exiting.append(node)
                node.gone.target = 1
                if reduceMotion { node.gone.cut(to: 1) }
            } else {
                node.detach()
            }
        }
        for (square, piece) in open { nodes[square] = makeNode(piece, at: square) }
        reapExiting()
    }

    // MARK: The model

    public func setModel(_ new: BoardModel, animated: Bool) { apply(new, animated: animated, glide: nil) }

    /// Another position of the same game, shown by a step or a click in the moves: the pieces glide on `arrive` and
    /// everything else cuts. Under Reduce Motion the pieces cut too.
    public func stepModel(_ new: BoardModel) { apply(new, animated: false, glide: reduceMotion ? nil : .arrive) }

    private func apply(_ new: BoardModel, animated: Bool, glide: SpringSpec?) {
        settleInFlight()
        let old = model
        model = new
        if new.orientation != old.orientation || geometry.q > 0 && geometry.orientation != new.orientation {
            geometry = BoardGeometry(q: geometry.q, orientation: new.orientation)
            stage.configure(geometry: geometry, scale: scale, palette: boardPalette)
            for (square, node) in nodes {
                node.cutTo(foot(square))
                node.row = geometry.row(square)
            }
            stage.drawPlates(shown.plates)
        }
        if let s = sent, new.sendState == .refused || new.position.key != s.base || new.position.key == s.after {
            sent = nil
        }
        if stashedPlaced != nil, press == nil { stashedPlaced = nil }
        beforeTriedSide = nil
        syncPieces(to: effectivePieces(new), animated: animated || glide != nil, spec: glide ?? .home)
        let landedSent = sent?.landed == true ? sent?.move : nil
        let previousPlates = shown.plates
        shown = Shown(new)
        if let landedSent { shown.lastMove = landedSent }
        shown.plates = previousPlates
        applyPlates(new.resultPlates, animated: animated)
        markCheck(old, new, animated: animated)
        holdMate(animated: animated)
        revalidateHand()
        refreshMarks()
        renderAll()
        updateDriver()
    }

    /// Cuts every move in flight to its end so a new model never waits on one.
    func settleInFlight() {
        var guardCount = 0
        while let next = scheduled.filter({ !$0.keep }).min(by: { $0.due < $1.due }), guardCount < 64 {
            guardCount += 1
            scheduled.removeAll { $0.id == next.id }
            clock = max(clock, next.due)
            next.run()
        }
        var rounds = 0
        while !tweens.isEmpty, rounds < 4 {
            rounds += 1
            let current = tweens
            tweens = []
            for tween in current {
                tween.update(1)
                tween.done?()
            }
        }
        for node in allNodes where !node.held {
            if node.isActive || node.onContact != nil || node.victim != nil {
                node.px.land()
                node.py.land()
                node.lift.cut(to: 0)
                node.travel = nil
                node.lowerPending = false
                node.victim?.gone.cut(to: 1)
                node.victim = nil
                node.dissolve = 1
                if let contact = node.onContact {
                    node.onContact = nil
                    contact()
                }
            }
        }
        for node in exiting where node.gone.target == 1 { node.gone.cut(to: 1) }
        reapExiting()
    }

    /// An arriving move changes the board under a hand. The hand keeps going if its piece can still move.
    func revalidateHand() {
        if let press {
            guard let node = nodes[press.from], node === press.node, model.movableSide == node.side, interactive else {
                cancelHand(home: true)
                return
            }
            let legal = legalDestinations(from: press.from, node: node)
            self.press?.legal = legal.set
            self.press?.aliases = legal.aliases
            if var sel = selection {
                sel.legal = legal.set
                sel.aliases = legal.aliases
                selection = sel
            }
        } else if let sel = selection {
            guard let node = nodes[sel.square], node === sel.node, interactive else {
                cancelHand(home: true)
                return
            }
            let legal = legalDestinations(from: sel.square, node: node)
            selection = Selection(square: sel.square, node: node, legal: legal.set, aliases: legal.aliases)
        }
    }

    // MARK: Plates

    /// The marks wait `resultBeat` after a landing that is still fresh. A result with no landing before it starts at once.
    func applyPlates(_ plates: [ResultPlate], animated: Bool) {
        let appearing = shown.plates.isEmpty && !plates.isEmpty
        shown.plates = plates
        guard appearing, animated else {
            stage.drawPlates(plates)
            stage.plateLayer.opacity = 1
            return
        }
        let wait = lastLanding.map { max(0, Motion.resultBeat - (clock - $0)) } ?? 0
        stage.plateLayer.opacity = 0
        stage.drawPlates(plates)
        after(wait) { [weak self] in
            guard let self else { return }
            self.resultLocked = true
            self.after(Motion.resultDead, keep: true) { [weak self] in self?.resultLocked = false }
            self.play(.end, weight: 0, haptic: false)
            if self.reduceMotion {
                self.stage.plateLayer.opacity = 1
            } else {
                self.tween(Motion.markDuration) { [weak self] t in self?.stage.plateLayer.opacity = Float(t) }
            }
        }
    }

    // MARK: Sound

    /// Builds the sounds off the main thread, so the first press never waits on them.
    func prepareSound() {
        guard soundFactory == nil, soundBoard == nil, !soundPreparing else { return }
        soundPreparing = true
        let provider = soundBankProvider
        Task.detached(priority: .utility) { [weak self] in
            let bank = provider()
            await MainActor.run { self?.receiveSound(bank) }
        }
    }

    func receiveSound(_ bank: SoundBank) {
        soundPreparing = false
        guard soundBoard == nil else { return }
        let made = SoundBoard(bank: bank)
        made.isMuted = soundMuted
        soundBoard = made
        soundArrived?()
    }

    /// True once a press can start the engine.
    public var soundIsReady: Bool { soundBoard != nil || soundFactory != nil }

    /// A press on a piece starts the engine, so it is warm by the time the piece lands.
    func warmSound() {
        guard !soundMuted else { return }
        sound()?.warm()
    }

    func sound() -> SoundBoard? {
        if let soundBoard { return soundBoard }
        guard let soundFactory else { return nil }
        let made = soundFactory()
        made.isMuted = soundMuted
        soundBoard = made
        return made
    }

    func play(_ event: SoundEvent, weight: Double, haptic: Bool, capture: Bool = false) {
        guard !soundMuted else { return }
        sound()?.play(event, weight: weight, haptic: haptic, capture: capture)
    }

    /// Stops the engine and gives the output buffer size back. The app calls it as it quits.
    public func shutdownSound() { soundBoard?.shutdown() }

    // MARK: Notes

    public func clearNotes() {
        guard !arrows.isEmpty || !markedSquares.isEmpty else { return }
        arrows = []
        markedSquares = []
        refreshMarks()
    }
}

extension PieceKind {
    /// Weight runs from the pawn at 0 to the king at 1 in five steps, which the sound maps to pitch.
    var weight: Double {
        switch self {
        case .pawn: 0
        case .knight, .bishop: 0.25
        case .rook: 0.5
        case .queen: 0.75
        case .king: 1
        }
    }
}
