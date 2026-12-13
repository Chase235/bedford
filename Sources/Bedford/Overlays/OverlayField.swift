import AppKit
import Design

/// A text field that takes the palette's colours, so the system accent never reaches the caret, the selection or a
/// focus ring.
final class OverlayTextField: NSTextField {
    var ink = OverlayInk() { didSet { if ink != oldValue { restyle() } } }
    var role = OverlayRoles.body { didSet { restyle() } }
    var hint = "" { didSet { restyle() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        cell?.isScrollable = true
        cell?.wraps = false
        restyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func restyle() {
        font = OverlayFonts.font(role)
        textColor = ink.ns(.text)
        placeholderAttributedString = NSAttributedString(
            string: hint, attributes: [.font: OverlayFonts.font(role), .foregroundColor: ink.ns(.textDim)])
        styleEditor()
    }

    func styleEditor() {
        guard let editor = currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = ink.ns(.text)
        editor.selectedTextAttributes = [
            .backgroundColor: ink.ns(ink.selection), .foregroundColor: ink.ns(.text),
        ]
        editor.textColor = ink.ns(.text)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { styleEditor() }
        return accepted
    }
}

/// A labelled single-line field with a hairline outline and its own focus ring.
final class OverlayField: OverlayView, NSTextFieldDelegate {
    let field = OverlayTextField(frame: .zero)
    var ink: OverlayInk { didSet { if ink != oldValue { field.ink = ink; needsDisplay = true } } }
    var onChange: ((String) -> Void)?
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?
    /// Tab inside the field editor is a character insert, so the card that owns the stops is asked to move focus.
    var onTab: ((Int) -> Void)?
    private(set) var isEditing = false

    init(label: String, hint: String, ink: OverlayInk = OverlayInk()) {
        self.ink = ink
        super.init(frame: .zero)
        field.ink = ink
        field.hint = hint
        field.delegate = self
        field.setAccessibilityLabel(label)
        addSubview(field)
    }

    override var acceptsFirstResponder: Bool { false }

    var text: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }

    override func layout() {
        super.layout()
        let height = OverlayFonts.lineHeight(OverlayRoles.body)
        let inset = OverlayMetrics.columnGap
        field.frame = CGRect(
            x: inset, y: ((bounds.height - height) / 2).rounded(.down), width: max(0, bounds.width - 2 * inset), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = OverlayMetrics.rowRadius
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        edge.lineWidth = OverlayMetrics.hairline
        ink.ns(isEditing ? .hairlineActive : .hairline).setStroke()
        edge.stroke()
        if isEditing { ink.strokeFocusRing(around: bounds, radius: radius) }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        isEditing = true
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        isEditing = false
        needsDisplay = true
    }

    func controlTextDidChange(_ notification: Notification) { onChange?(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            onReturn?()
        case #selector(NSResponder.cancelOperation(_:)):
            onEscape?()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            guard let onTab else { return false }
            onTab(selector == #selector(NSResponder.insertTab(_:)) ? 1 : -1)
        default:
            return false
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }
}
