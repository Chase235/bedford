import AppKit
import Design
import Game

/// The foot of the record. Its parts follow the plan: the actions of a game in play as words, Evaluate and its answer in
/// review, and the transport in Watch.
final class RecordFootView: OverlayView {
    var ink = OverlayInk() {
        didSet {
            guard ink != oldValue else { return }
            for button in allButtons { button.ink = ink }
            slider.ink = ink
            needsDisplay = true
        }
    }

    private(set) var plan = RecordFootPlan(mode: .none)
    /// Named in the help of the buttons that ask them for something.
    var opponentName: String?
    private var actionButtons: [GameActionKind: OverlayButton] = [:]
    private let evaluate = OverlayButton(title: "Evaluate", style: .outline)
    private let playPause = OverlayButton(title: "Play", style: .outline)
    private let analyse = OverlayButton(title: "Analyse", style: .word)
    let copyGame = OverlayButton(title: RecordFootPlan.copyTitle, style: .word)
    let keepGame = OverlayButton(title: RecordFootPlan.keepTitle, style: .word)
    let slider = SpeedSlider(stops: 9, position: 0, valueWords: "")
    private var drawn: [DrawnText] = []
    private var rules: [CGRect] = []
    private var holdingTitle: String?

    var onAction: ((GameActionKind) -> Void)?
    var onEvaluate: (() -> Void)?
    var onStopEvaluating: (() -> Void)?
    var onAnalyse: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onSpeed: ((Double) -> Void)?
    var onCopyGame: (() -> Void)?
    var onKeepGame: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(evaluate)
        addSubview(playPause)
        addSubview(analyse)
        analyse.onPress = { [weak self] in self?.onAnalyse?() }
        addSubview(slider)
        addSubview(copyGame)
        copyGame.onPress = { [weak self] in self?.onCopyGame?() }
        addSubview(keepGame)
        keepGame.onPress = { [weak self] in self?.onKeepGame?() }
        evaluate.onPress = { [weak self] in
            guard let self else { return }
            if plan.evaluating?.isRunning == true { onStopEvaluating?() } else { onEvaluate?() }
        }
        playPause.onPress = { [weak self] in self?.onPlayPause?() }
        slider.onChange = { [weak self] position in self?.onSpeed?(position) }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Moves controls")
    }

    var buttons: [OverlayButton] { Array(actionButtons.values) + [evaluate, analyse, playPause, copyGame, keepGame] }
    private var allButtons: [OverlayButton] { buttons }

    /// What Tab visits in the foot: the plan's actions in order, then Evaluate or Play, then the speed slider.
    var focusStops: [NSView] {
        var stops: [NSView] = plan.actions.compactMap { actionButtons[$0.kind] }.filter { !$0.isHidden && $0.isOn }
        for button in [evaluate, analyse, keepGame, copyGame, playPause] where !button.isHidden && button.isOn { stops.append(button) }
        if !slider.isHidden { stops.append(slider) }
        return stops
    }

    var actionTitles: [String] {
        plan.actions.compactMap { actionButtons[$0.kind] }.map(\.title)
    }

    func button(for kind: GameActionKind) -> OverlayButton? { actionButtons[kind] }
    var evaluateButton: OverlayButton { evaluate }
    var transportButton: OverlayButton { playPause }
    var analyseButton: OverlayButton { analyse }

    func apply(_ plan: RecordFootPlan) {
        self.plan = plan
        for kind in actionButtons.keys where !plan.actions.contains(where: { $0.kind == kind }) {
            actionButtons[kind]?.isHidden = true
        }
        for action in plan.actions {
            let button = actionButtons[action.kind] ?? makeButton(for: action.kind)
            button.title = RecordFootPlan.word(for: action)
            button.spokenTitle = action.title
            button.isOn = action.isEnabled
            button.hold = action.hold
            let help = RecordFootHelp.words(for: action.kind, opponent: opponentName)
            button.toolTip = help
            button.helpText = action.hold == nil ? help : help + ". Hold for one second."
            button.style = .word
            button.isHidden = false
        }
        setAccessibilityValue(plan.words.spoken)
        evaluate.isHidden = plan.mode != .review
        analyse.isHidden = plan.mode != .review
        analyse.title = plan.depth?.isAnalysing == true ? "Stop" : "Analyse"
        analyse.spokenTitle = plan.depth?.isAnalysing == true ? "Stop the analysis" : "Analyse the game"
        evaluate.isOn = plan.depth?.isAnalysing != true
        let evaluateHelp = RecordFootHelp.evaluate(running: plan.evaluating?.isRunning == true)
        evaluate.toolTip = evaluateHelp
        evaluate.helpText = evaluateHelp
        let analyseHelp = RecordFootHelp.analyse(running: plan.depth?.isAnalysing == true)
        analyse.toolTip = analyseHelp
        analyse.helpText = analyseHelp
        for (button, help) in [(playPause, RecordFootHelp.playPause), (copyGame, RecordFootHelp.copyGame)] {
            button.toolTip = help
            button.helpText = help
        }
        playPause.isHidden = plan.mode != .watch
        slider.isHidden = plan.mode != .watch
        copyGame.isHidden = !plan.copiesGame
        keepGame.isHidden = !plan.keepsGame
        if let kept = plan.keep {
            keepGame.title = kept ? RecordFootPlan.keptTitle : RecordFootPlan.keepTitle
            keepGame.spokenTitle = kept ? "Stop keeping this game" : "Keep this game"
        }
        if let evaluating = plan.evaluating { evaluate.title = evaluating.buttonTitle }
        if let transport = plan.transport {
            playPause.title = transport.isPlaying ? "Pause" : (transport.isFinished ? "Replay" : "Play")
            playPause.glyph = transport.isPlaying ? .pause : .play
            slider.set(stops: transport.hasClocks ? PaceScale.multiplierStops.count : PaceScale.beatStops.count, position: transport.speedPosition)
            slider.valueWords = transport.speedLabel
        }
        needsLayout = true
        needsDisplay = true
    }

    private func makeButton(for kind: GameActionKind) -> OverlayButton {
        let button = OverlayButton(title: "", style: .word, ink: ink)
        button.onPress = { [weak self] in self?.onAction?(kind) }
        button.onHoldChange = { [weak self] holding in
            self?.holdingTitle = holding ? self?.actionButtons[kind]?.title : nil
            self?.needsDisplay = true
        }
        actionButtons[kind] = button
        addSubview(button)
        return button
    }

    /// Set by Moves when the room is short: the foot gives up its hints and keeps each engine line to one row, so no
    /// word is cut mid-line. The opening's name goes too, and the accuracy line while an evaluation is shown.
    var isCompact = false {
        didSet {
            guard isCompact != oldValue else { return }
            needsLayout = true
            needsDisplay = true
        }
    }

    func height(forWidth width: CGFloat) -> CGFloat { measure(width: width, placing: false) }

    override func layout() {
        super.layout()
        _ = measure(width: bounds.width, placing: true)
    }

    private func measure(width: CGFloat, placing: Bool) -> CGFloat {
        let pad = RecordMetrics.footPad(width: width)
        let inner = max(0, width - 2 * pad)
        var y = pad / 2
        var items: [DrawnText] = []
        var shown: [CGRect] = []
        func paragraph(_ text: String, role: OverlayRole, color: ColorToken? = nil, lines: Int? = nil, indent: CGFloat = 0) {
            var height = ink.wrappedHeight(text, role: role, width: inner - indent)
            if let lines {
                // The typesetter's own row, which in the mono face is taller than the font's ascent and descent. A cap
                // cut from the font's figures falls short of the last row, and that row is drawn as an ellipsis.
                height = min(height, CGFloat(lines) * ink.wrappedHeight("X", role: role, width: inner))
            }
            items.append(DrawnText(
                text: text, role: role, rect: CGRect(x: pad + indent, y: y, width: inner - indent, height: height),
                color: color, wraps: true))
            y += height
        }
        switch plan.mode {
        case .none:
            break
        case .play:
            let start = pad - RecordMetrics.footButtonInset
            var x = start
            for action in plan.actions {
                guard let button = actionButtons[action.kind] else { continue }
                let w = ceil(button.intrinsicWidth(padding: RecordMetrics.footButtonInset))
                if x > start, x + w > pad + inner {
                    x = start
                    y += RecordMetrics.buttonHeight + RecordMetrics.buttonGap
                }
                if placing { button.frame = CGRect(x: x, y: y, width: w, height: RecordMetrics.buttonHeight) }
                x += w + RecordMetrics.buttonGap
            }
            y += RecordMetrics.buttonHeight
            if let note = plan.reviewNote {
                y += OverlayMetrics.labelGap
                paragraph(note, role: OverlayRoles.label, color: .textDim)
            }
            if let hint = plan.holdHint, !isCompact {
                y += OverlayMetrics.labelGap
                paragraph(holdingTitle.map { "Keep holding to \($0.lowercased())." } ?? hint, role: OverlayRoles.label, color: .textDim, lines: 1)
            }
            for line in plan.words.lines {
                y += OverlayMetrics.labelGap
                paragraph(line.text, role: OverlayRoles.label, color: line.color, lines: 1)
            }
        case .review:
            guard let evaluating = plan.evaluating else { break }
            if let opening = plan.depth?.opening, !isCompact {
                paragraph(opening, role: OverlayRoles.label, color: .textDim, lines: 2)
                y += OverlayMetrics.labelGap
            }
            let w = ceil(evaluate.intrinsicWidth(padding: Metrics.padding))
            if placing {
                evaluate.frame = CGRect(x: pad, y: y, width: w, height: RecordMetrics.buttonHeight)
                analyse.frame = CGRect(
                    x: pad + w + OverlayMetrics.labelGap, y: y, width: ceil(analyse.intrinsicWidth(padding: RecordMetrics.footButtonInset)),
                    height: RecordMetrics.buttonHeight)
            }
            let used = analyse.isHidden
                ? pad + w : pad + w + OverlayMetrics.labelGap + ceil(analyse.intrinsicWidth(padding: RecordMetrics.footButtonInset))
            y += placeCopyGame(after: used, y: y, pad: pad, inner: inner, placing: placing)
            y += RecordMetrics.buttonHeight
            if let hint = plan.reviewHint, !isCompact {
                y += OverlayMetrics.labelGap
                paragraph(hint, role: OverlayRoles.label, color: .textFaint)
            }
            if let line = plan.depth?.line, !(isCompact && evaluating.reading != nil) {
                y += OverlayMetrics.labelGap
                paragraph(line, role: OverlayRoles.body, color: .text)
            }
            if let note = evaluating.note {
                y += OverlayMetrics.labelGap
                paragraph(note, role: OverlayRoles.body, color: .text)
            }
            if let reading = evaluating.reading {
                y += OverlayMetrics.columnGap
                shown.append(CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.hairline))
                y += OverlayMetrics.columnGap
                paragraph(reading.line, role: OverlayRoles.body, color: .text)
                if let source = evaluating.source {
                    paragraph(source, role: OverlayRoles.data, color: .textDim)
                }
                if !evaluating.lines.isEmpty { y += OverlayMetrics.labelGap }
                for line in evaluating.lines {
                    paragraph(line, role: OverlayRoles.dataText, color: .text, lines: isCompact ? 1 : 2)
                    y += OverlayMetrics.labelGap
                }
            }
        case .watch:
            guard let transport = plan.transport else { break }
            if let opening = plan.depth?.opening, !isCompact {
                paragraph(opening, role: OverlayRoles.label, color: .textDim, lines: 2)
                y += OverlayMetrics.labelGap
            }
            let w = ceil(playPause.intrinsicWidth(padding: Metrics.padding)) + OverlayMetrics.paletteRowText
            if placing { playPause.frame = CGRect(x: pad, y: y, width: w, height: RecordMetrics.buttonHeight) }
            y += placeCopyGame(after: pad + w, y: y, pad: pad, inner: inner, placing: placing)
            y += RecordMetrics.buttonHeight + OverlayMetrics.labelGap
            if placing { slider.frame = CGRect(x: pad, y: y, width: inner, height: RecordMetrics.sliderHeight) }
            y += RecordMetrics.sliderHeight + OverlayMetrics.labelGap
            paragraph(transport.speedLabel, role: OverlayRoles.dim, color: .textDim)
            y += OverlayMetrics.labelGap
            paragraph(transport.kindLine, role: OverlayRoles.label, color: .textDim)
            if !isCompact {
                y += OverlayMetrics.labelGap
                paragraph(RecordFootPlan.watchHint, role: OverlayRoles.label, color: .textFaint)
            }
        }
        y += pad
        if placing {
            drawn = items
            rules = shown
        }
        return y
    }

    override func draw(_ dirtyRect: NSRect) {
        ink.ns(.hairline).setFill()
        for rule in rules { rule.fill() }
        for item in drawn {
            if item.wraps {
                ink.drawWrapped(item.text, role: item.role, in: item.rect, color: item.color)
            } else {
                ink.drawLine(item.text, role: item.role, in: item.rect, color: item.color)
            }
        }
    }
}
