import AppKit
import Design
import QuartzCore

/// Moves' first line as the card draws it: the label in the group label's style at the left, its key at the right as
/// New game's key sits, and the row hover band under the pointer.
final class MovesLineLayer: QuietLayer {
    private let fill = QuietLayer()
    private let title = TextLayer()
    private let trailing = TextLayer()

    override init() {
        super.init()
        fill.cornerRadius = RailMetrics.rowRadius
        fill.cornerCurve = .continuous
        for layer in [fill, title, trailing] { addSublayer(layer) }
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(key: String?, size: CGSize, hovered: Bool, drawing: RailDrawing) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let palette = drawing.palette
        let inset = RailMetrics.padding - RailMetrics.rowInset
        fill.frame = CGRect(origin: .zero, size: size)
        fill.isHidden = !hovered
        fill.backgroundColor = palette[.rowHover]
        var right = size.width - inset
        if let key {
            let width = RailFonts.width(key, font: RailFonts.data)
            trailing.isHidden = false
            trailing.set(key, font: RailFonts.data, color: palette[.textDim], alignment: .right, scale: drawing.scale)
            trailing.place(x: right - width, centerY: size.height / 2, width: width)
            right -= width + RailMetrics.nameGap
        } else {
            trailing.isHidden = true
        }
        // On a band, the label steps up to textDim, as a row's faint text does.
        title.set(
            "Moves", font: RailFonts.label, color: palette[hovered ? .textDim : .textFaint], kern: RailFonts.labelKern,
            scale: drawing.scale)
        title.place(x: inset, centerY: size.height / 2, width: right - inset)
    }
}

/// The keyboard's hold on Moves' first line. It draws pli's ring and nothing else, takes no click, and presses on Return
/// or Space. The pointer goes through the rail's own tracking, as a row's does.
@MainActor
final class MovesLineButton: NSView {
    var onActivate: (() -> Void)?
    var returnFocus: (() -> Void)?
    var allowsFocus = false
    private(set) var hasFocus = false
    let ring = QuietLayer()

    var palette: Appearance = .graphite {
        didSet { ring.borderColor = palette.colors.text.cgColor() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ring.cornerRadius = RailMetrics.rowRadius
        ring.cornerCurve = .continuous
        ring.borderColor = palette.colors.text.cgColor()
        layer?.addSublayer(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Moves")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { allowsFocus }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        withoutActions { ring.frame = CGRect(origin: .zero, size: newSize) }
    }

    override func becomeFirstResponder() -> Bool {
        guard allowsFocus else { return false }
        hasFocus = true
        showRing()
        return true
    }

    override func resignFirstResponder() -> Bool {
        allowsFocus = false
        hasFocus = false
        showRing()
        return true
    }

    private func showRing() {
        withoutActions { ring.borderWidth = hasFocus && FocusVisibility.isVisible ? RailMetrics.focusRing : 0 }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76, 49: onActivate?()
        case 53: returnFocus?()
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onActivate?()
        return true
    }
}

extension MovesLineButton: FocusRingHost {
    func focusVisibilityChanged() { showRing() }
}
