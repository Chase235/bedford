import AppKit
import Design

/// A button drawn in the palette. A word, an outline or a solid plate, in that order of weight. An action that cannot
/// be undone takes a hold: the plate fills over `hold` seconds and the action runs only if the press lasts that long.
final class OverlayButton: OverlayView {
    enum Style { case word, outline, solid }
    enum Glyph { case play, pause }

    var glyph: Glyph? { didSet { if glyph != oldValue { needsDisplay = true } } }

    var title: String { didSet { if title != oldValue { needsDisplay = true; syncAccessibility() } } }
    /// What the screen reader says when the drawn word is a short form.
    var spokenTitle: String? { didSet { if spokenTitle != oldValue { syncAccessibility() } } }
    var style: Style { didSet { if style != oldValue { needsDisplay = true } } }
    var ink: OverlayInk { didSet { if ink != oldValue { needsDisplay = true; recolorFill() } } }
    var isOn = true {
        didSet {
            guard isOn != oldValue else { return }
            needsDisplay = true
            syncAccessibility()
        }
    }

    /// Seconds to hold, or nil for a plain press.
    var hold: TimeInterval? { didSet { syncAccessibility() } }
    var onPress: (() -> Void)?
    var helpText: String? { didSet { syncAccessibility() } }
    /// What a hold says while it is held, for the owner to show.
    var onHoldChange: ((Bool) -> Void)?
    private(set) var isHovered = false
    private(set) var isHolding = false
    private var holdTask: Task<Void, Never>?
    private let fill = QuietLayer()
    private var area: NSTrackingArea?

    init(title: String, style: Style = .word, ink: OverlayInk = OverlayInk(), hold: TimeInterval? = nil) {
        self.title = title
        self.style = style
        self.ink = ink
        self.hold = hold
        super.init(frame: .zero)
        layer?.addSublayer(fill)
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.opacity = 0
        recolorFill()
        syncAccessibility()
    }

    override var acceptsFirstResponder: Bool { isOn }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    /// The width the title needs, whole points, for a row of words.
    func intrinsicWidth(padding: CGFloat) -> CGFloat {
        let size = NSString(string: title).size(withAttributes: ink.attributes(OverlayRoles.body))
        return ceil(size.width) + 2 * padding
    }

    private func recolorFill() {
        fill.backgroundColor = ink.cg(ink.selection)
    }

    private var plate: CGRect { bounds }

    override func layout() {
        super.layout()
        withoutActions {
            fill.bounds = CGRect(origin: .zero, size: bounds.size)
            fill.position = CGPoint(x: 0, y: bounds.midY)
            fill.cornerRadius = OverlayMetrics.rowRadius
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = OverlayMetrics.rowRadius
        let shape = NSBezierPath(roundedRect: plate, xRadius: radius, yRadius: radius)
        var textColor: ColorToken = isOn ? .text : .textFaint
        switch style {
        case .word:
            if isHovered, isOn {
                ink.ns(.rowHover).setFill()
                shape.fill()
            }
        case .outline:
            if isHovered, isOn {
                ink.ns(.rowHover).setFill()
                shape.fill()
            }
            let edge = NSBezierPath(
                roundedRect: plate.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            edge.lineWidth = OverlayMetrics.hairline
            ink.ns(isOn ? .hairlineActive : .hairline).setStroke()
            edge.stroke()
        case .solid:
            ink.ns(isOn ? .text : .hairline).setFill()
            shape.fill()
            textColor = isOn ? .bg : .textFaint
        }
        var textBox = plate
        if let glyph {
            let side = OverlayMetrics.paletteRowText - 4
            let box = CGRect(x: plate.minX + OverlayMetrics.columnGap + 4, y: plate.midY - side / 2, width: side, height: side)
            drawGlyph(glyph, in: box, color: ink.ns(textColor))
            textBox.origin.x += side
            textBox.size.width -= side
        }
        ink.drawLine(title, role: OverlayRoles.body, in: textBox, color: textColor, alignment: .center)
        if window?.firstResponder === self, isOn, FocusVisibility.isVisible { ink.strokeFocusRing(around: plate, radius: radius) }
    }

    private func drawGlyph(_ glyph: Glyph, in box: CGRect, color: NSColor) {
        color.setFill()
        switch glyph {
        case .play:
            let path = NSBezierPath()
            path.move(to: CGPoint(x: box.minX, y: box.minY))
            path.line(to: CGPoint(x: box.maxX, y: box.midY))
            path.line(to: CGPoint(x: box.minX, y: box.maxY))
            path.close()
            path.fill()
        case .pause:
            let bar = box.width / 3
            NSBezierPath(rect: CGRect(x: box.minX, y: box.minY, width: bar, height: box.height)).fill()
            NSBezierPath(rect: CGRect(x: box.maxX - bar, y: box.minY, width: bar, height: box.height)).fill()
        }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
        endHold(fired: false)
    }

    override func mouseDown(with event: NSEvent) {
        guard isOn else { return }
        if hold != nil { beginHold() } else { Canvas.pressView(self, down: true, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isOn else { return }
        if hold == nil { Canvas.pressView(self, down: false, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        if hold != nil {
            endHold(fired: false)
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onPress?()
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isOn, event.charactersIgnoringModifiers == " " || event.keyCode == 36 || event.keyCode == 76 else {
            super.keyDown(with: event)
            return
        }
        if event.isARepeat { return }
        if hold != nil { beginHold() } else { onPress?() }
    }

    override func keyUp(with event: NSEvent) {
        if hold != nil, event.charactersIgnoringModifiers == " " || event.keyCode == 36 || event.keyCode == 76 {
            endHold(fired: false)
        } else {
            super.keyUp(with: event)
        }
    }

    override func resignFirstResponder() -> Bool {
        endHold(fired: false)
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    // MARK: Hold

    func beginHold() {
        guard let seconds = hold, !isHolding else { return }
        isHolding = true
        onHoldChange?(true)
        let sweep = CABasicAnimation(keyPath: "transform.scale.x")
        sweep.fromValue = 0
        sweep.toValue = 1
        sweep.duration = seconds
        sweep.timingFunction = CAMediaTimingFunction(name: .linear)
        withoutActions {
            fill.opacity = 1
            fill.add(sweep, forKey: "hold")
        }
        holdTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.endHold(fired: true)
        }
    }

    func endHold(fired: Bool) {
        guard isHolding else { return }
        isHolding = false
        holdTask?.cancel()
        holdTask = nil
        withoutActions {
            fill.removeAnimation(forKey: "hold")
            fill.opacity = 0
        }
        onHoldChange?(false)
        if fired { onPress?() }
    }

    // MARK: Accessibility

    private func syncAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(spokenTitle ?? title)
        setAccessibilityEnabled(isOn)
        if let helpText {
            setAccessibilityHelp(helpText)
        } else if hold != nil {
            setAccessibilityHelp("Hold for one second to confirm.")
        } else {
            setAccessibilityHelp(nil)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isOn else { return false }
        // A press by assistive technology has no duration, so it starts the hold and the action follows when it ends.
        if hold != nil { beginHold() } else { onPress?() }
        return true
    }
}
