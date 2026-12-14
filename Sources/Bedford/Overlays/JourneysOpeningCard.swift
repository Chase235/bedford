import AppKit
import Design
import Journeys

/// The opening's words, approved by Chase on 2026-12-12 (`state/2026-12-12-journeys-opening-words.md`) and tightened
/// after the persona walkthroughs of 2026-12-13.
enum OpeningWords {
    static let levelTitle = "How’s your chess these days?"
    static let levelLine = "Pick the closest. It sets where each journey begins, and you can change your mind later."
    /// The page header over the ten puzzles on the puzzle board.
    static let placementTitle = "Find your starting square"
    static func placementFigure(_ games: Int) -> String {
        "Lichess puzzle rating, earned over \(games) \(games == 1 ? "puzzle" : "puzzles")"
    }
    static let placementBody =
        "Ten puzzles, about five minutes. They find your place in each journey so you skip what you already know, and your puzzle rating stays put."
    static let play = "Play the ten puzzles"
    static let skip = "Skip ahead, trust my answer"
    static let threeTitle = "Three to start you off"
    static func threeLine(_ level: Level) -> String {
        "Picked for \(level.name.lowercased()) players, three at a time. Swap any you’ve already walked."
    }
    static let swap = "Swap it"
    static let reviewTime = "A few minutes of review each day"
    static let reviewNote =
        "The positions that got away come back, spaced out on purpose. All three journeys share this one daily slot, so review never piles up."
    static let setOff = "Set off"
    static func page(_ step: Int) -> String { "\(step) of 3" }
}

/// Three segments for the opening's three parts: the level, the ten puzzles, the first three journeys. Those done
/// and the one underway are filled.
final class OpeningSteps: NSView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var step = 1 {
        didSet {
            needsDisplay = true
            setAccessibilityValue(OpeningWords.page(step))
        }
    }
    static let size = CGSize(width: 3 * 28 + 2 * 4, height: 4)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityValue(OpeningWords.page(step))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        for segment in 0..<3 {
            let rect = CGRect(x: CGFloat(segment) * 32, y: (bounds.height - 4) / 2, width: 28, height: 4)
            ink.ns(segment < step ? .text : .hairlineActive).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }
    }
}

/// The five answers to the level question, each a wrapped line over the level's name. The chosen one takes the
/// selection fill; Up and Down move it.
final class LevelList: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var chosen: Level? {
        didSet {
            guard chosen != oldValue else { return }
            needsDisplay = true
            accessibilityCache = nil
            setAccessibilityValue(chosen?.name)
        }
    }
    var onChoose: ((Level) -> Void)?
    private var accessibilityCache: [PressElement]?
    static let pad: CGFloat = 10
    static let gap: CGFloat = 2

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(OpeningWords.levelTitle)
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    func height(width: CGFloat) -> CGFloat {
        Level.allCases.reduce(0) { $0 + rowHeight($1, width: width) + Self.gap } - Self.gap
    }

    private func rowHeight(_ level: Level, width: CGFloat) -> CGFloat {
        let text = width - 2 * Self.pad
        return Self.pad + ink.wrappedHeight(level.answer, role: OverlayRoles.body, width: text) + 2
            + OverlayFonts.lineHeight(OverlayRoles.labelDim) + Self.pad
    }

    private func rows() -> [(Level, CGRect)] {
        var y: CGFloat = 0
        return Level.allCases.map { level in
            let height = rowHeight(level, width: bounds.width)
            defer { y += height + Self.gap }
            return (level, CGRect(x: 0, y: y, width: bounds.width, height: height))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (level, rect) in rows() {
            if level == chosen {
                ink.ns(ink.selection).setFill()
                NSBezierPath(roundedRect: rect, xRadius: OverlayMetrics.rowRadius, yRadius: OverlayMetrics.rowRadius).fill()
            }
            let inner = rect.insetBy(dx: Self.pad, dy: Self.pad)
            let answer = ink.wrappedHeight(level.answer, role: OverlayRoles.body, width: inner.width)
            ink.drawWrapped(
                level.answer, role: OverlayRoles.body, in: CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: answer),
                color: level == chosen ? .text : nil)
            ink.drawLine(
                level.name, role: OverlayRoles.labelDim,
                in: CGRect(x: inner.minX, y: inner.minY + answer + 2, width: inner.width, height: OverlayFonts.lineHeight(OverlayRoles.labelDim)))
        }
        if window?.firstResponder === self, FocusVisibility.isVisible {
            ink.strokeFocusRing(around: bounds, radius: OverlayMetrics.rowRadius)
        }
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func layout() {
        super.layout()
        accessibilityCache = nil
    }

    override func accessibilityChildren() -> [Any]? {
        if let cached = accessibilityCache { return cached }
        let elements = rows().map { level, rect -> PressElement in
            let element = PressElement()
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(level.name)
            element.setAccessibilityValue(level == chosen ? 1 : 0)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(rect)
            element.press = { [weak self] in self?.onChoose?(level) }
            return element
        }
        accessibilityCache = elements
        return elements
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (level, _) = rows().first(where: { $0.1.contains(point) }) { onChoose?(level) }
    }

    override func keyDown(with event: NSEvent) {
        let all = Level.allCases
        let index = chosen.flatMap { all.firstIndex(of: $0) }
        switch event.keyCode {
        case 125: onChoose?(all[min(all.count - 1, index.map { $0 + 1 } ?? 0)])
        case 126: onChoose?(all[max(0, index.map { $0 - 1 } ?? 0)])
        default: super.keyDown(with: event)
        }
    }
}

/// The Journeys opening: the level question with the placement offer, then the first three journeys and the daily
/// review time. One card, two pages; the placement puzzles themselves run on the puzzle board between them.
final class JourneysOpeningCard: OverlayCardView, OverlayCard {
    let model: AppModel
    private let levels = LevelList(frame: .zero)
    private let primary = OverlayButton(title: "", style: .solid)
    private let secondary = OverlayButton(title: OpeningWords.skip, style: .outline)
    private let steps = OpeningSteps(frame: .zero)
    private var swaps: [OverlayButton] = []
    private let minutes: OverlaySegmented

    init(model: AppModel) {
        self.model = model
        minutes = OverlaySegmented(
            label: OpeningWords.reviewTime, segments: DailyCap.choices.map { Segment("\($0) min") },
            selected: DailyCap.choices.firstIndex(of: model.journeys.draft.minutes) ?? 1)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        for view in [levels, primary, secondary, minutes, steps] as [NSView] { addSubview(view) }
        for _ in 0..<3 {
            let swap = OverlayButton(title: OpeningWords.swap, style: .word)
            swaps.append(swap)
            addSubview(swap)
        }
        if model.journeys.draft.level == nil, let rating = model.journeys.lichessPuzzles?.rating,
            (model.journeys.lichessPuzzles?.games ?? 0) > 0
        {
            model.chooseLevel(Level(puzzleRating: rating))
        }
        levels.chosen = model.journeys.draft.level
        levels.onChoose = { [weak self] level in
            self?.model.chooseLevel(level)
            self?.refresh()
        }
        primary.onPress = { [weak self] in self?.pressPrimary() }
        secondary.onPress = { [weak self] in
            guard let self, self.model.journeys.draft.level != nil else { return }
            self.model.skipPlacement()
            self.refresh()
            self.window?.makeFirstResponder(self.primary)
        }
        for (index, swap) in swaps.enumerated() {
            swap.onPress = { [weak self] in
                guard let self, self.model.journeys.draft.picks.indices.contains(index) else { return }
                self.model.journeys.draft.swap(self.model.journeys.draft.picks[index])
                self.refresh()
            }
        }
        minutes.onChange = { [weak self] index in self?.model.journeys.draft.minutes = DailyCap.choices[index] }
    }

    private var stage: OpeningStage { model.journeys.opening }

    var openingFocus: NSView? { stage == .level ? levels : primary }

    override var tabStops: [NSView] {
        switch stage {
        case .level: [levels, secondary, primary]
        case .firstThree: swaps + [minutes, primary]
        }
    }

    override func inkDidChange() {
        for button in [primary, secondary] + swaps { button.ink = ink }
        levels.ink = ink
        steps.ink = ink
        minutes.ink = ink
    }

    private func pressPrimary() {
        switch stage {
        case .level:
            guard model.journeys.draft.level != nil else { return }
            onClose?()
            Task { await model.startPlacement() }
        case .firstThree:
            onClose?()
            Task { await model.setOffJourneys() }
        }
    }

    private func refresh() {
        levels.chosen = model.journeys.draft.level
        if let host = superview?.bounds.size { place(in: host) }
        needsDisplay = true
    }

    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.formWidth + 60, host.width - 2 * Metrics.inset))
        let height = layOut(width: width, measuring: true)
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: max(Metrics.inset, ((host.height - height) / 2).rounded()), width: width,
            height: height)
        layOut(width: width)
    }

    @discardableResult
    private func layOut(width: CGFloat, measuring: Bool = false) -> CGFloat {
        let pad = Metrics.padding
        let inner = width - 2 * pad
        let line = OverlayFonts.lineHeight(OverlayRoles.body)
        var y = pad
        var items: [DrawnText] = []
        func title(_ text: String) {
            items.append(DrawnText(text: text, role: OverlayRoles.display, rect: CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.paletteHeader)))
            y += OverlayMetrics.paletteHeader + OverlayMetrics.labelGap
        }
        func wrapped(_ text: String, role: OverlayRole = OverlayRoles.dim, x: CGFloat? = nil, width: CGFloat? = nil) {
            let w = width ?? inner
            let height = ink.wrappedHeight(text, role: role, width: w)
            items.append(DrawnText(text: text, role: role, rect: CGRect(x: x ?? pad, y: y, width: w, height: height), wraps: true))
            y += height
        }
        let draft = model.journeys.draft
        levels.isHidden = stage != .level
        secondary.isHidden = stage != .level
        minutes.isHidden = stage != .firstThree
        for swap in swaps { swap.isHidden = stage != .firstThree }

        switch stage {
        case .level:
            title(OpeningWords.levelTitle)
            wrapped(OpeningWords.levelLine)
            if let rating = model.journeys.lichessPuzzles?.rating, let games = model.journeys.lichessPuzzles?.games, games > 0 {
                y += OverlayMetrics.sectionGap
                let figure = OverlayRoles.display
                let figureWidth = ceil(ink.width(of: String(rating), role: figure)) + OverlayMetrics.columnGap
                items.append(DrawnText(text: String(rating), role: figure, rect: CGRect(x: pad, y: y, width: figureWidth, height: OverlayMetrics.paletteHeader)))
                items.append(
                    DrawnText(
                        text: OpeningWords.placementFigure(games), role: OverlayRoles.dim,
                        rect: CGRect(x: pad + figureWidth, y: y, width: inner - figureWidth, height: OverlayMetrics.paletteHeader)))
                y += OverlayMetrics.paletteHeader
            }
            y += OverlayMetrics.sectionGap
            let height = levels.height(width: inner)
            if !measuring { levels.frame = CGRect(x: pad, y: y, width: inner, height: height) }
            y += height + OverlayMetrics.sectionGap
            wrapped(OpeningWords.placementBody)
            primary.title = OpeningWords.play
            primary.isOn = draft.level != nil
            secondary.isOn = draft.level != nil
        case .firstThree:
            title(OpeningWords.threeTitle)
            wrapped(OpeningWords.threeLine(draft.level ?? .club))
            y += OverlayMetrics.sectionGap
            let swapWidth = ceil(ink.width(of: OpeningWords.swap, role: OverlayRoles.body)) + 24
            let text = inner - swapWidth - OverlayMetrics.columnGap
            for (index, id) in draft.picks.enumerated() {
                guard let journey = JourneyDesk.journey(id) else { continue }
                let top = y
                items.append(DrawnText(text: journey.name, role: OverlayRoles.body, rect: CGRect(x: pad, y: y, width: text, height: line)))
                y += line
                wrapped(journey.line, width: text)
                y += 2
                let join = Counted.joinLine(steps: journey.steps.count, join: draft.joins[id] ?? 0)
                items.append(
                    DrawnText(text: join, role: OverlayRoles.labelDim, rect: CGRect(x: pad, y: y, width: text, height: OverlayFonts.lineHeight(OverlayRoles.labelDim))))
                y += OverlayFonts.lineHeight(OverlayRoles.labelDim)
                if !measuring, swaps.indices.contains(index) {
                    swaps[index].frame = CGRect(
                        x: pad + inner - swapWidth, y: (top + (y - top - OverlayMetrics.controlHeight) / 2).rounded(), width: swapWidth,
                        height: OverlayMetrics.controlHeight)
                }
                y += OverlayMetrics.sectionGap
            }
            items.append(DrawnText(text: OpeningWords.reviewTime, role: OverlayRoles.body, rect: CGRect(x: pad, y: y, width: inner, height: line)))
            y += line + OverlayMetrics.labelGap
            if !measuring { minutes.frame = CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.controlHeight) }
            y += OverlayMetrics.controlHeight + OverlayMetrics.labelGap
            wrapped(OpeningWords.reviewNote)
            primary.title = OpeningWords.setOff
            primary.isOn = true
        }

        y += OverlayMetrics.sectionGap + 4
        let buttonWidth = max(120, ceil(ink.width(of: primary.title, role: OverlayRoles.body)) + 40)
        if !measuring {
            primary.frame = CGRect(x: pad + inner - buttonWidth, y: y, width: buttonWidth, height: OverlayMetrics.controlHeight)
            let skipWidth = ceil(ink.width(of: OpeningWords.skip, role: OverlayRoles.body)) + 40
            secondary.frame = CGRect(
                x: pad + inner - buttonWidth - OverlayMetrics.columnGap - skipWidth, y: y, width: skipWidth,
                height: OverlayMetrics.controlHeight)
        }
        if !measuring {
            steps.step = stage == .level ? 1 : 3
            steps.frame = CGRect(
                x: pad, y: y + (OverlayMetrics.controlHeight - 8) / 2, width: OpeningSteps.size.width, height: 8)
        }
        y += OverlayMetrics.controlHeight + pad
        if !measuring {
            drawn = items
            switch stage {
            case .level: setAccessibilityLabel(OpeningWords.levelTitle)
            case .firstThree: setAccessibilityLabel(OpeningWords.threeTitle)
            }
        }
        return y
    }
}
