import AppKit
import Design
import QuartzCore

/// A word in an outline, for the status line. A button with a hold drawn as a fill that grows across it, linear over
/// `Motion.hold`, and a plain one answers on release. It takes focus by Tab and shows the app's own ring.
@MainActor
public final class StageButton: NSView {
    public var title: String { didSet { if title != oldValue { redraw(); invalidateIntrinsicContentSize() } } }
    public var appearanceTokens: Design.Appearance = .graphite { didSet { redraw() } }
    public var scale: CGFloat = 2 { didSet { redraw() } }
    public var onPress: (@MainActor () -> Void)?
    public var isEnabled = true { didSet { redraw() } }
    /// Filled in the text color with the label in the background color, the weight of the iPhone's solid button.
    public var isPrimary = false { didSet { redraw() } }

    public let hold: HoldGesture?
    private let back = QuietLayer()
    private let fill = QuietLayer()
    private let label = QuietTextLayer()
    private let ring = QuietShapeLayer()
    private var isHovered = false
    private var isFocused = false { didSet { redraw() } }
    private var tracking: NSTrackingArea?

    public init(title: String, hold: TimeInterval? = nil, gesture: HoldGesture? = nil) {
        self.title = title
        self.hold = gesture ?? hold.map { HoldGesture(duration: $0) }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(back)
        layer?.addSublayer(fill)
        layer?.addSublayer(label)
        layer?.addSublayer(ring)
        self.hold?.onBegin = { [weak self] in self?.startFill() }
        self.hold?.onCancel = { [weak self] in self?.clearFill() }
        self.hold?.onComplete = { [weak self] in
            self?.clearFill()
            self?.onPress?()
        }
        redraw()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { isEnabled }
    public override var canBecomeKeyView: Bool { isEnabled }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    public static func width(of title: String) -> CGFloat {
        Faces.width(title, TypeRoles.name) + 2 * StageMetrics.buttonPadding
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: Self.width(of: title), height: StageMetrics.buttonHeight)
    }

    public override func layout() {
        super.layout()
        redraw()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        redraw()
    }

    /// The drawn plate: the button's height or less, centered in a taller hit area.
    private var plate: CGRect {
        let height = min(bounds.height, StageMetrics.buttonHeight)
        return CGRect(x: 0, y: ((bounds.height - height) / 2).rounded(.down), width: bounds.width, height: height)
    }

    /// True while the fill is running, so a test can see the hold is drawn.
    public var isFilling: Bool { fill.animation(forKey: "hold") != nil }

    private func redraw() {
        let colors = appearanceTokens.colors
        let size = plate.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.frame = plate
        back.cornerRadius = StageMetrics.buttonRadius
        back.cornerCurve = .continuous
        back.borderWidth = isPrimary ? 0 : 1
        back.borderColor = colors.cg(isEnabled ? .hairlineActive : .hairline)
        if isPrimary {
            back.backgroundColor = colors.cg(!isEnabled ? .hairlineActive : isHovered ? .textDim : .text)
        } else {
            back.backgroundColor = isHovered && isEnabled ? colors.cg(.rowHover) : nil
        }
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.position = CGPoint(x: 1, y: plate.midY)
        fill.bounds = CGRect(x: 0, y: 0, width: max(0, size.width - 2), height: max(0, size.height - 2))
        fill.cornerRadius = max(0, StageMetrics.buttonRadius - 1)
        fill.cornerCurve = .continuous
        fill.backgroundColor = colors.cg(.hairlineActive)
        fill.isHidden = fill.animation(forKey: "hold") == nil
        let role = isEnabled ? TypeRoles.name : TypeRoles.nameFinished
        let line = Faces.lineHeight(role)
        label.frame = CGRect(x: 0, y: plate.minY + ((size.height - line) / 2).rounded(.down), width: size.width, height: line)
        Ink.set(
            label, title, role: role, colors: colors, scale: scale, alignment: .center,
            color: isPrimary && isEnabled ? colors.cg(.bg) : nil)
        let outset = StageMetrics.focusRingOutset
        ring.frame = bounds
        ring.path = CGPath(
            roundedRect: plate.insetBy(dx: -outset, dy: -outset), cornerWidth: StageMetrics.buttonRadius + outset,
            cornerHeight: StageMetrics.buttonRadius + outset, transform: nil)
        ring.fillColor = nil
        ring.strokeColor = colors.cg(.text)
        ring.lineWidth = StageMetrics.focusRingStroke
        ring.isHidden = !(isFocused && FocusVisibility.isVisible)
        CATransaction.commit()
    }

    private func startFill() {
        let width = max(0, bounds.width - 2)
        let grow = CABasicAnimation(keyPath: "bounds.size.width")
        grow.fromValue = 0
        grow.toValue = width
        grow.duration = hold?.duration ?? Motion.hold
        grow.timingFunction = CAMediaTimingFunction(name: .linear)
        fill.isHidden = false
        fill.add(grow, forKey: "hold")
    }

    private func clearFill() {
        fill.removeAnimation(forKey: "hold")
        redraw()
    }

    // MARK: Pointer

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
        redraw()
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        redraw()
    }

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if hold == nil { Canvas.pressView(self, down: true, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        beginPress()
    }

    public override func mouseUp(with event: NSEvent) {
        Canvas.pressView(self, down: false, reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        endPress(inside: inside)
    }

    public func beginPress() {
        if let hold { hold.begin() }
    }

    public func endPress(inside: Bool = true) {
        if let hold {
            if inside { hold.end() } else { hold.cancel() }
        } else if inside, isEnabled {
            onPress?()
        }
    }

    // MARK: Keyboard

    public override func becomeFirstResponder() -> Bool {
        isFocused = true
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        hold?.cancel()
        isFocused = false
        return super.resignFirstResponder()
    }

    public var showsFocusRing: Bool { isFocused && FocusVisibility.isVisible }

    public override func keyDown(with event: NSEvent) {
        guard event.keyCode == 36 || event.keyCode == 49 || event.keyCode == 76 else {
            super.keyDown(with: event)
            return
        }
        if !event.isARepeat { beginPress() }
    }

    public override func keyUp(with event: NSEvent) {
        guard event.keyCode == 36 || event.keyCode == 49 || event.keyCode == 76 else {
            super.keyUp(with: event)
            return
        }
        endPress()
    }

    // MARK: Accessibility

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .button }
    public override func accessibilityLabel() -> String? { title }
    public override func accessibilityHelp() -> String? {
        hold == nil ? nil : "Hold for one second to confirm."
    }

    public override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        if let hold { hold.begin() } else { onPress?() }
        return true
    }
}

extension StageButton: FocusRingHost {
    func focusVisibilityChanged() { redraw() }
}
