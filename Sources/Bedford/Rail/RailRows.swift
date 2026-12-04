import AppKit
import Design
import QuartzCore

/// What a row layer needs besides the row.
struct RailDrawing {
    var palette: RailPalette
    var scale: CGFloat
    var animatesMarks = true
}

/// One row of the rail: a band, a mark, two lines of text, the row's number, and for a challenge its two answers.
/// Parts a row does not use stay hidden, so a row keeps its layers as its content changes.
final class RailRowLayer: QuietLayer {
    private let fill = QuietLayer()
    private let title = TextLayer()
    private let number = TextLayer()
    private let detail = TextLayer()
    private let acceptBox = QuietLayer()
    private let declineBox = QuietLayer()
    private let acceptText = TextLayer()
    private let declineText = TextLayer()
    private var mark: MarkLayer?

    override init() {
        super.init()
        fill.cornerRadius = RailMetrics.rowRadius
        fill.cornerCurve = .continuous
        for box in [acceptBox, declineBox] {
            box.cornerRadius = RailMetrics.segmentRadius
            box.cornerCurve = .continuous
            box.borderWidth = RailMetrics.hairline
        }
        for layer in [fill, acceptBox, declineBox, title, number, detail, acceptText, declineText] { addSublayer(layer) }
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(_ item: RailItem, size: CGSize, hovered: Bool, drawing: RailDrawing, armed: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let palette = drawing.palette
        let inset = RailMetrics.padding - RailMetrics.rowInset
        let onBand = item.isActive || hovered
        // On a band, faint text steps up to textDim, since textFaint falls under 4.5 to 1 on surfaceRaised.
        let faint: ColorToken = onBand ? .textDim : .textFaint
        fill.frame = CGRect(origin: .zero, size: CGSize(width: size.width, height: RailMetrics.rowHeight + (item.hasButtons ? RailMetrics.challengeExtra : 0) + (armed ? RailMetrics.armedExtra : 0)))
        fill.isHidden = !onBand
        fill.backgroundColor = palette[item.isActive ? .surfaceRaised : .rowHover]

        var textX = inset
        if let state = item.mark {
            let layer = mark ?? MarkLayer(mark: state)
            if mark == nil {
                mark = layer
                addSublayer(layer)
            }
            layer.set(state, appearance: palette.appearance, animated: drawing.animatesMarks)
            layer.isHidden = false
            layer.position = CGPoint(x: inset + RailMetrics.markDiameter / 2, y: RailMetrics.firstLine)
            textX = inset + RailMetrics.markDiameter + RailMetrics.markGap
        } else {
            mark?.isHidden = true
        }

        var right = size.width - inset
        if let value = item.number {
            let text = "\(value)"
            let width = RailFonts.width(text, font: RailFonts.data)
            number.isHidden = false
            number.set(text, font: RailFonts.data, color: palette[item.isActive ? .textDim : faint], alignment: .right, scale: drawing.scale)
            number.place(x: right - width, centerY: RailMetrics.firstLine, width: width)
            right -= width + RailMetrics.nameGap
        } else {
            number.isHidden = true
        }
        let dim = item.isFinished || item.isDimmed
        title.set(
            item.title, font: RailFonts.name, color: palette[dim ? faint : .text], truncation: .middle, scale: drawing.scale)
        title.place(x: textX, centerY: RailMetrics.firstLine, width: right - textX)
        if armed {
            // The two keys are two lines, so the words are never cut.
            detail.set(RailWords.armedDrawn, font: RailFonts.data, color: palette[.text], wraps: true, scale: drawing.scale)
            detail.block(x: textX, y: RailMetrics.secondLine - detail.lineHeight / 2, width: size.width - inset - textX, lines: 2)
        } else {
            detail.set(item.secondLine, font: RailFonts.data, color: palette[faint], scale: drawing.scale)
            detail.place(x: textX, centerY: RailMetrics.secondLine, width: size.width - inset - textX)
        }

        let answers = item.canAnswer
        let withdraws = item.canWithdraw
        for layer in [acceptBox, acceptText] { layer.isHidden = !(answers || withdraws) }
        for layer in [declineBox, declineText] { layer.isHidden = !answers }
        var buttons: [(QuietLayer, TextLayer, CGRect, String)] = []
        if answers {
            let rects = RailGeometry.answerButtons(width: size.width, armed: armed)
            buttons = [(acceptBox, acceptText, rects.accept, "Accept"), (declineBox, declineText, rects.decline, "Decline")]
        } else if withdraws {
            buttons = [(acceptBox, acceptText, RailGeometry.withdrawButton(width: size.width), RailWords.withdraw)]
        }
        for (box, text, rect, label) in buttons {
            box.frame = rect
            box.borderColor = palette[.hairlineActive]
            text.set(label, font: RailFonts.name, color: palette[.text], alignment: .center, scale: drawing.scale)
            text.place(x: rect.minX, centerY: rect.midY, width: rect.width)
        }
    }
}

/// An action as a row: a hairline outline, the label at the left and an optional key at the right. A hovered action
/// takes the hover band.
final class ActionRowLayer: QuietLayer {
    private let fill = QuietLayer()
    private let outline = QuietLayer()
    private let title = TextLayer()
    private let trailing = TextLayer()
    private let plus = IconLayer()
    private var plusTurned = false

    override init() {
        super.init()
        for layer in [fill, outline] {
            layer.cornerRadius = RailMetrics.rowRadius
            layer.cornerCurve = .continuous
        }
        outline.borderWidth = RailMetrics.hairline
        for layer in [fill, outline, title, trailing, plus] { addSublayer(layer) }
        plus.isHidden = true
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(
        _ label: String, key: String?, size: CGSize, hovered: Bool, drawing: RailDrawing, centered: Bool = false,
        prominent: Bool = false, reduceMotion: Bool = true
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let palette = drawing.palette
        let inset = RailMetrics.padding - RailMetrics.rowInset
        let local = CGRect(origin: .zero, size: size)
        fill.frame = local
        fill.isHidden = !hovered && !prominent
        fill.backgroundColor = prominent ? (hovered ? Self.lifted(palette[.text]) : palette[.text]) : palette[.rowHover]
        outline.frame = local
        outline.isHidden = prominent
        outline.borderColor = palette[.hairline]
        let ink = prominent ? palette[.surface] : palette[.text]
        var right = size.width - inset
        if let key {
            let width = RailFonts.width(key, font: RailFonts.data)
            trailing.isHidden = false
            let keyInk = prominent ? (palette[.surface].copy(alpha: 0.62) ?? palette[.surface]) : palette[.textDim]
            trailing.set(key, font: RailFonts.data, color: keyInk, alignment: .right, scale: drawing.scale)
            trailing.place(x: right - width, centerY: size.height / 2, width: width)
            right -= width + RailMetrics.nameGap
        } else {
            trailing.isHidden = true
        }
        plus.isHidden = !prominent
        var left = inset
        if prominent {
            plus.set(.plus, size: 14, color: ink)
            if centered {
                let group = 22 + RailFonts.width(label, font: RailFonts.name)
                left = min(((size.width - group) / 2).rounded(), right - group) + 22
            } else {
                left += 22
            }
            plus.position = CGPoint(x: left - 15, y: size.height / 2)
            turnPlus(hovered, reduceMotion: reduceMotion)
        }
        title.set(
            label, font: RailFonts.name, color: ink, alignment: centered && !prominent ? .center : .left, scale: drawing.scale)
        title.place(x: left, centerY: size.height / 2, width: right - left)
    }

    /// The plus makes a quarter turn while the pointer is over the button and turns back when it leaves. A quarter
    /// turn lands on the same shape, so only the motion shows.
    private func turnPlus(_ turned: Bool, reduceMotion: Bool) {
        guard turned != plusTurned else { return }
        plusTurned = turned
        let angle: CGFloat = turned ? .pi / 2 : 0
        let from = (plus.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? (turned ? 0 : .pi / 2)
        plus.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        guard !reduceMotion else { return }
        let spring = CASpringAnimation(perceptualDuration: 0.25, bounce: 0)
        spring.keyPath = "transform.rotation.z"
        spring.fromValue = from
        spring.toValue = angle
        spring.duration = spring.settlingDuration
        plus.add(spring, forKey: "turn")
    }

    private static func lifted(_ color: CGColor) -> CGColor {
        NSColor(cgColor: color)?.blended(withFraction: 0.4, of: .white)?.cgColor ?? color
    }
}

/// The part of a row that answers the pointer and the screen reader. It draws nothing: the row's layers live in the
/// card, so a still shows them, and this view sits over them holding a tracking area and an accessibility element.
/// It lets every click through, and the panel routes it by the row's place.
final class RailRowView: NSView {
    /// Enter and exit only. A row never listens for mouse moves, so nothing runs while the pointer rests or moves
    /// inside one.
    static let trackingOptions: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]

    let target: RailTarget
    weak var panel: RailPanel?

    init(target: RailTarget, panel: RailPanel) {
        self.target = target
        self.panel = panel
        super.init(frame: .zero)
        setAccessibilityElement(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var tracksHover: Bool {
        switch target {
        case .newGame, .segment, .row, .action, .moves: true
        case .accept, .decline, .withdraw: false
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        guard tracksHover else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: Self.trackingOptions, owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { panel?.pointerEntered(target) }
    override func mouseExited(with event: NSEvent) { panel?.pointerExited(target) }

    override func accessibilityPerformPress() -> Bool {
        panel?.activate(target)
        return true
    }

    override func isAccessibilitySelected() -> Bool { panel?.isSelected(target) ?? false }
}
