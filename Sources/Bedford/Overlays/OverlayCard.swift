import AppKit
import Design

/// What the overlay host needs from each card it presents.
@MainActor
protocol OverlayCard: NSView {
    var onClose: (() -> Void)? { get set }
    var ink: OverlayInk { get set }
    /// Sizes and places the card inside a host of this size.
    func place(in host: CGSize)
    /// What takes keyboard focus when the card opens.
    var openingFocus: NSView? { get }
    /// Called once the card is on screen, so it can read the model and fill its fields.
    func opened()
}

extension OverlayCard {
    func opened() {}
}

/// A piece of text a card draws in its own pass, with the place and role it was given when laid out.
struct DrawnText {
    var text: String
    var role: OverlayRole
    var rect: CGRect
    var color: ColorToken?
    var wraps = false
    var alignment: NSTextAlignment = .left
}

/// Draws a list of texts above a card layer, and takes no click.
final class OverlayTextPlate: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var items: [DrawnText] = [] { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for item in items {
            if item.wraps {
                ink.drawWrapped(item.text, role: item.role, in: item.rect, color: item.color)
            } else {
                ink.drawLine(item.text, role: item.role, in: item.rect, color: item.color, alignment: item.alignment)
            }
        }
    }
}

/// The shared body of the three cards: the card layer under everything, the text drawn in one pass, and Tab through the
/// controls the card names.
class OverlayCardView: OverlayView {
    let cardLayer = OverlayCardLayer()
    private let plate = OverlayTextPlate(frame: .zero)
    var drawn: [DrawnText] = [] { didSet { plate.items = drawn } }
    var onClose: (() -> Void)?
    /// Drawn inside the game container: no card, no title, no close button. The container's chip names it.
    var embedded = false { didSet { cardLayer.isHidden = embedded } }
    var ink = OverlayInk() {
        didSet {
            guard ink != oldValue else { return }
            cardLayer.ink = ink
            plate.ink = ink
            inkDidChange()
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        cardLayer.level = .overlay
        layer?.insertSublayer(cardLayer, at: 0)
        addSubview(plate)
    }

    /// The controls Tab visits, in order.
    var tabStops: [NSView] { [] }

    func inkDidChange() {}

    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    override func layout() {
        super.layout()
        withoutActions {
            cardLayer.frame = bounds
        }
        plate.frame = bounds
    }

    func moveFocus(by delta: Int) {
        FocusVisibility.set(true)
        let stops = tabStops.filter { !$0.isHiddenOrHasHiddenAncestor && $0.acceptsFirstResponder }
        guard !stops.isEmpty, let window else { return }
        let current = stops.firstIndex { stop in
            if let editor = window.firstResponder as? NSView { return editor === stop || editor.isDescendant(of: stop) }
            return false
        }
        let next = current.map { ($0 + delta + stops.count) % stops.count } ?? (delta > 0 ? 0 : stops.count - 1)
        window.makeFirstResponder(stops[next])
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onClose?()
        case 48: moveFocus(by: event.modifierFlags.contains(.shift) ? -1 : 1)
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { onClose?() }
}
