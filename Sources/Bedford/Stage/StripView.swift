import AppKit
import Board
import Design
import Rules
import QuartzCore

/// The small pieces beside a name: one flat silhouette each, in one tone, drawn once for each kind, colour and scale.
@MainActor
enum TakenSprites {
    private struct Key: Hashable {
        var kind: PieceKind
        var color: SRGB
        var scale: CGFloat
        var pieceSet: PieceSet
    }

    private static var images: [Key: CGImage] = [:]

    /// Settings sets it, and a strip redrawn after the change takes the new set.
    static var pieceSet: PieceSet = .bedford

    static func image(_ kind: PieceKind, color: SRGB, scale: CGFloat) -> CGImage {
        let key = Key(kind: kind, color: color, scale: scale, pieceSet: pieceSet)
        if let held = images[key] { return held }
        let made = PieceLab.silhouette(
            kind, color: color, points: Double(StageMetrics.takenHeight), scale: Double(scale), pieceSet: pieceSet)
        images[key] = made
        return made
    }

    static let order: [PieceKind] = [.pawn, .knight, .bishop, .rook, .queen]
}

/// One side's row: the name, the rating, the pieces taken and the lead, and at the right edge the clock. The clock's
/// low-time plate arrives once on the mark transition and then holds still.
@MainActor
public final class StripView: NSView {
    public private(set) var state: StripState?
    public var showsDetails = true { didSet { if showsDetails != oldValue { relayout() } } }
    /// Focus keeps the clock and leaves the name out.
    public var clockOnly = false { didSet { if clockOnly != oldValue { relayout() } } }
    public var appearanceTokens: Design.Appearance = .graphite { didSet { if appearanceTokens != oldValue { redraw() } } }
    public var scale: CGFloat = 2 { didSet { if scale != oldValue { redraw() } } }
    public var now: @MainActor () -> ContinuousClock.Instant = { .now }

    private let nameLayer = QuietTextLayer()
    /// The side's color before the name, as Lichess marks its players, so the rows say who has which pieces.
    let sideMark = QuietLayer()
    static let sideMarkSize: CGFloat = 10
    private let ratingLayer = QuietTextLayer()
    private let leadLayer = QuietTextLayer()
    private let clockLayer = QuietTextLayer()
    private let plateLayer = QuietLayer()
    private let takenHost = QuietLayer()
    private struct ClockPaint: Equatable {
        var text: String
        var token: ColorToken
        var appearance: Design.Appearance
        var scale: CGFloat
    }

    private var lastPaint: ClockPaint?
    private var lowShown = false
    private var hasDrawnClock = false
    public private(set) var lowArrivals = 0
    public private(set) var clockText = ""
    public private(set) var lowPlateIsShown = false
    public private(set) var takenCount = 0
    public private(set) var showsRating = false
    public private(set) var showsName = true
    /// Width at the right, beside the clock, that the status line holds when it shares this row.
    public var reservedRight: CGFloat = 0 { didSet { if reservedRight != oldValue { relayout() } } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        guard let root = layer else { return }
        for item in [takenHost, plateLayer] { root.addSublayer(item) }
        for item in [nameLayer, ratingLayer, leadLayer, clockLayer] { root.addSublayer(item) }
        sideMark.cornerRadius = Self.sideMarkSize / 2
        sideMark.borderWidth = 1
        root.addSublayer(sideMark)
        plateLayer.opacity = 0
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    /// Replaces the strip's state. A change of game starts the clock afresh, with no plate arriving.
    public func apply(_ next: StripState?, newGame: Bool = false) {
        if newGame { hasDrawnClock = false; lowShown = false }
        state = next
        redraw()
    }

    public func redraw() {
        lastPaint = nil
        let colors = appearanceTokens.colors
        guard let state else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for item in [nameLayer, ratingLayer, leadLayer, clockLayer, plateLayer, takenHost, sideMark] { item.isHidden = true }
            CATransaction.commit()
            return
        }
        let name = [state.title, state.name].compactMap { $0 }.joined(separator: " ")
        Ink.set(nameLayer, name, role: TypeRoles.name, colors: colors, scale: scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sideMark.backgroundColor = Self.sideFill(state.side).cgColor()
        sideMark.borderColor = colors.textFaint.cgColor()
        CATransaction.commit()
        Ink.set(ratingLayer, state.rating.map(String.init) ?? "", role: TypeRoles.data, colors: colors, scale: scale)
        Ink.set(leadLayer, state.leadText ?? "", role: TypeRoles.dataRaised, colors: colors, scale: scale)
        refreshClock()
        relayout()
        setAccessibilityLabel(accessibilityText())
    }

    // MARK: Layout

    private var clockWidth: CGFloat { ceil(Faces.advance(TypeRoles.clockToMove) * CGFloat(StageMetrics.clockDigits)) }

    /// The width held back for the clock and the plate's inner padding, so the left side never reaches it. The clock's
    /// figures end on the board's edge, the same for both players, and the low-time plate hangs past them into the margin.
    private var clockReserve: CGFloat { clockWidth + StageMetrics.clockPlatePadding }

    private func relayout() {
        guard let state else { return }
        let colors = appearanceTokens.colors
        let size = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gap = StageMetrics.textGap
        let nameLine = Faces.lineHeight(TypeRoles.name)
        let dataLine = Faces.lineHeight(TypeRoles.data)
        let mark = Self.sideMarkSize + gap
        let available = max(0, size.width - clockReserve - reservedRight - gap - mark)
        let name = (nameLayer.string as? String) ?? ""
        let whole = Faces.width(name, TypeRoles.name)
        // Beside the status line's buttons a cut name reads as another word, so it goes whole or not at all.
        showsName = !clockOnly && (reservedRight == 0 || whole <= available)
        let nameWidth = showsName ? min(whole, available) : 0
        nameLayer.isHidden = !showsName
        sideMark.isHidden = !showsName
        let nameY = ((size.height - nameLine) / 2).rounded(.down)
        sideMark.frame = CGRect(
            x: 0, y: (nameY + (nameLine - Self.sideMarkSize) / 2).rounded(), width: Self.sideMarkSize, height: Self.sideMarkSize)
        nameLayer.frame = CGRect(x: showsName ? mark : 0, y: nameY, width: nameWidth, height: nameLine)
        var x = showsName ? mark + nameWidth + gap : 0

        let rating = (ratingLayer.string as? String) ?? ""
        let ratingWidth = Faces.width(rating, TypeRoles.data)
        showsRating = showsName && showsDetails && !rating.isEmpty && x + ratingWidth <= available
        ratingLayer.isHidden = !showsRating
        if showsRating {
            ratingLayer.frame = CGRect(x: x, y: ((size.height - dataLine) / 2).rounded(.down), width: ratingWidth, height: dataLine)
            x += ratingWidth + gap
        }

        takenHost.sublayers = nil
        takenCount = 0
        takenHost.isHidden = true
        leadLayer.isHidden = true
        if showsDetails, !state.taken.isEmpty {
            placeTaken(state, from: x, limit: available, in: size, colors: colors)
        }

        let clockLine = Faces.lineHeight(TypeRoles.clockToMove)
        let hasClock = state.clock != nil
        clockLayer.isHidden = !hasClock
        clockLayer.frame = CGRect(
            x: size.width - clockWidth, y: ((size.height - clockLine) / 2).rounded(.down),
            width: clockWidth, height: clockLine)
        layoutPlate(size: size, colors: colors)
        CATransaction.commit()
    }

    /// The groups of taken pieces that fit in `limit` points, each a kind and a count, and the width they take.
    private func takenGroups(_ state: StripState, limit: CGFloat) -> (groups: [(kind: PieceKind, count: Int)], width: CGFloat) {
        let side = StageMetrics.takenHeight
        let counts = Dictionary(grouping: state.taken, by: { $0 }).mapValues(\.count)
        var groups: [(kind: PieceKind, count: Int)] = []
        var width: CGFloat = 0
        for kind in TakenSprites.order {
            guard let n = counts[kind], n > 0 else { continue }
            let own = CGFloat(n - 1) * StageMetrics.takenAdvance + side
            let next = width + (groups.isEmpty ? 0 : StageMetrics.takenGroupGap) + own
            if next > limit { break }
            groups.append((kind, n))
            width = next
        }
        return (groups, width)
    }

    /// The width the left side takes with everything it can show, so the stage can tell whether the status line fits
    /// on this line.
    public var naturalWidth: CGFloat {
        guard let state else { return 0 }
        let gap = StageMetrics.textGap
        var width = Faces.width([state.title, state.name].compactMap { $0 }.joined(separator: " "), TypeRoles.name)
        if showsDetails {
            if let rating = state.rating { width += gap + Faces.width(String(rating), TypeRoles.data) }
            let taken = takenGroups(state, limit: .infinity)
            if !taken.groups.isEmpty {
                width += gap + taken.width
                if let lead = state.leadText { width += gap + Faces.width(lead, TypeRoles.dataRaised) }
            }
        }
        return ceil(width)
    }

    /// The width the clock holds back at the right edge.
    public var reservedForClock: CGFloat { clockReserve }

    private func placeTaken(_ state: StripState, from start: CGFloat, limit: CGFloat, in size: CGSize, colors: ColorTokens) {
        let side = StageMetrics.takenHeight
        let plan = takenGroups(state, limit: max(0, limit - start))
        guard !plan.groups.isEmpty else { return }
        takenHost.isHidden = false
        takenHost.frame = CGRect(origin: .zero, size: size)
        let top = ((size.height - side) / 2).rounded(.down)
        var x = start
        for group in plan.groups {
            let image = TakenSprites.image(group.kind, color: colors.textDim, scale: scale)
            for index in 0..<group.count {
                let layer = QuietLayer()
                layer.contents = image
                layer.contentsScale = scale
                layer.frame = CGRect(x: x + CGFloat(index) * StageMetrics.takenAdvance, y: top, width: side, height: side)
                takenHost.addSublayer(layer)
            }
            x += CGFloat(group.count - 1) * StageMetrics.takenAdvance + side + StageMetrics.takenGroupGap
            takenCount += group.count
        }
        let end = start + plan.width
        if let lead = state.leadText {
            let role = TypeRoles.dataRaised
            let width = Faces.width(lead, role)
            let line = Faces.lineHeight(role)
            let leadX = end + StageMetrics.textGap
            if leadX + width <= limit {
                leadLayer.isHidden = false
                leadLayer.frame = CGRect(x: leadX, y: ((size.height - line) / 2).rounded(.down), width: width, height: line)
            }
        }
    }

    private func layoutPlate(size: CGSize, colors: ColorTokens) {
        guard state?.clock != nil else {
            plateLayer.isHidden = true
            return
        }
        let text = clockText
        let width = ceil(Faces.advance(TypeRoles.clockToMove) * CGFloat(max(text.count, 1))) + 2 * StageMetrics.clockPlatePadding
        let line = Faces.lineHeight(TypeRoles.clockToMove)
        let height = min(line + 4, size.height)
        plateLayer.isHidden = false
        plateLayer.frame = CGRect(x: size.width + StageMetrics.clockPlatePadding - width, y: ((size.height - height) / 2).rounded(.down), width: width, height: height)
        plateLayer.cornerRadius = StageMetrics.clockPlateRadius
        plateLayer.cornerCurve = .continuous
        plateLayer.backgroundColor = colors.cg(.surfaceRaised)
    }

    // MARK: The clock

    /// Draws the clock's text and low-time plate for the time now. Called by the stage's one clock timer.
    public func refreshClock() {
        let colors = appearanceTokens.colors
        guard let state, let display = state.clock else {
            clockText = ""
            lowPlateIsShown = false
            return
        }
        let at = now()
        let text = display.text(at: at)
        let role = state.isToMove ? TypeRoles.clockToMove : TypeRoles.clockWaiting
        let paint = ClockPaint(text: text, token: role.color, appearance: appearanceTokens, scale: scale)
        if paint != lastPaint {
            lastPaint = paint
            clockText = text
            Ink.set(clockLayer, text, role: role, colors: colors, scale: scale, alignment: .right)
        }
        let low = display.isLow(at: at)
        if low != lowShown {
            lowShown = low
            setPlate(shown: low, animated: low && hasDrawnClock)
            if low && hasDrawnClock {
                lowArrivals += 1
                announceLow(text)
            }
        }
        hasDrawnClock = true
        layoutPlate(size: bounds.size, colors: colors)
    }

    private func setPlate(shown: Bool, animated: Bool) {
        lowPlateIsShown = shown
        plateLayer.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plateLayer.opacity = shown ? 1 : 0
        CATransaction.commit()
        guard animated else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Motion.markDuration
        let c = Motion.markCurve
        fade.timingFunction = CAMediaTimingFunction(controlPoints: c.x1, c.y1, c.x2, c.y2)
        plateLayer.add(fade, forKey: "arrive")
    }

    private func announceLow(_ text: String) {
        guard window != nil, let state else { return }
        let who = state.name
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [
                .announcement: "Low time for \(who). \(text) left.",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
    }

    /// Seconds until the clock's text or low state next changes, or nil when it holds still.
    public func nextChange() -> Duration? {
        guard let state, let display = state.clock, display.runs else { return nil }
        let left = display.remaining(at: now())
        guard left > .zero else { return nil }
        let ms = max(0, Int(min(left / .milliseconds(1), 1e15)))
        var delay: Int
        switch display.scale {
        case .realTime:
            delay = ms < 10_000 ? (ms % 100 == 0 ? 100 : ms % 100) : (ms % 1000 == 0 ? 1000 : ms % 1000)
        case .correspondence:
            let seconds = ms / 1000
            let unit = seconds >= 86_400 ? 3600 : seconds >= 60 ? 60 : 1
            let into = (seconds % unit) * 1000 + ms % 1000
            delay = into == 0 ? unit * 1000 : into
        }
        let threshold: Duration
        switch display.scale {
        case .realTime(let initial): threshold = ClockRules.realTimeLowThreshold(initial: initial)
        case .correspondence(let period): threshold = ClockRules.correspondenceLowThreshold(period: period)
        }
        if left >= threshold {
            let toLow = Int(min((left - threshold) / .milliseconds(1), 1e15)) + 1
            delay = min(delay, toLow)
        }
        return .milliseconds(max(1, delay) + 1)
    }

    // MARK: Accessibility

    var nameFrame: CGRect { nameLayer.frame }

    /// White's disc is the light of the app's text, Black's nearly black; both carry a ring so either reads on either
    /// appearance.
    static func sideFill(_ side: Side) -> SRGB {
        side == .white ? SRGB(hex: 0xEAEDF0) : SRGB(hex: 0x0A0C0E)
    }

    static func luminance(_ c: SRGB) -> Double {
        func lin(_ v: UInt8) -> Double {
            let s = Double(v) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
    }

    private func accessibilityText() -> String {
        guard let state else { return "" }
        var parts = [[state.title, state.name].compactMap { $0 }.joined(separator: " "), state.side == .white ? "White" : "Black"]
        if showsDetails, let rating = state.rating { parts.append("rated \(rating)") }
        if let clock = state.clock { parts.append("clock \(clock.text(at: now()))") }
        if state.isToMove { parts.append("to move") }
        if showsDetails, !state.taken.isEmpty {
            parts.append("has taken " + state.taken.map(\.rawValue).joined(separator: ", "))
            if state.lead > 0 { parts.append("ahead by \(state.lead)") }
        }
        return parts.joined(separator: ", ")
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .group }

    public override func accessibilityLabel() -> String? {
        let side = state.map { $0.side == .white ? "White" : "Black" } ?? ""
        return side.isEmpty ? nil : "\(side) player. \(accessibilityText())"
    }
}
