import AppKit
import Design

/// One choice in a row of choices.
struct Segment: Equatable {
    var title: String
    /// What VoiceOver reads when the drawn title is short.
    var spoken: String
    var isOn = true

    init(_ title: String, spoken: String? = nil, isOn: Bool = true) {
        self.title = title
        self.spoken = spoken ?? title
        self.isOn = isOn
    }
}

private final class SegmentElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }
}

/// A row of exclusive choices. The chosen one takes the palette's selection fill and an outline, so it reads without
/// hue. Left and Right choose the next one that is on.
final class OverlaySegmented: OverlayView {
    var segments: [Segment] { didSet { if segments != oldValue { needsDisplay = true; accessibilityCache = nil } } }
    var selected: Int { didSet { if selected != oldValue { needsDisplay = true; accessibilityCache = nil } } }
    var ink: OverlayInk { didSet { if ink != oldValue { needsDisplay = true } } }
    var onChange: ((Int) -> Void)?
    private var accessibilityCache: [SegmentElement]?
    var label: String { didSet { setAccessibilityLabel(label) } }

    init(label: String, segments: [Segment], selected: Int, ink: OverlayInk = OverlayInk()) {
        self.label = label
        self.segments = segments
        self.selected = selected
        self.ink = ink
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(label)
    }

    override var acceptsFirstResponder: Bool { segments.contains { $0.isOn } }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    func rect(of index: Int) -> CGRect {
        guard !segments.isEmpty else { return .zero }
        // A segment is as wide as its words need, and the spare room is shared evenly, so a long word is never cut.
        let words = segments.map { ceil(ink.width(of: $0.title, role: OverlayRoles.body)) }
        // A row too full for the usual padding gives up padding before it cuts its last word.
        let padding = min(24, max(12, (bounds.width - words.reduce(0, +)) / CGFloat(segments.count)))
        let needs = words.map { $0 + padding }
        let spare = max(0, bounds.width - needs.reduce(0, +)) / CGFloat(segments.count)
        let widths = needs.map { $0 + spare }
        let start = widths.prefix(index).reduce(0, +)
        return CGRect(x: start.rounded(), y: 0, width: widths[index].rounded(), height: bounds.height)
    }

    func index(at point: CGPoint) -> Int? {
        segments.indices.first { rect(of: $0).contains(point) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = OverlayMetrics.rowRadius
        let outline = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        outline.lineWidth = OverlayMetrics.hairline
        ink.ns(.hairline).setStroke()
        outline.stroke()
        for (index, segment) in segments.enumerated() {
            let box = rect(of: index)
            var color: ColorToken = segment.isOn ? .textDim : .textFaint
            if index == selected {
                let plate = NSBezierPath(roundedRect: box.insetBy(dx: 2, dy: 2), xRadius: radius - 2, yRadius: radius - 2)
                ink.ns(ink.selection).setFill()
                plate.fill()
                color = .text
            }
            ink.drawLine(segment.title, role: OverlayRoles.body, in: box.insetBy(dx: 6, dy: 0), color: color, alignment: .center)
        }
        if window?.firstResponder === self, FocusVisibility.isVisible { ink.strokeFocusRing(around: bounds, radius: radius) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = index(at: point), segments[index].isOn { choose(index) }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: step(-1)
        case 124: step(1)
        default: super.keyDown(with: event)
        }
    }

    private func step(_ delta: Int) {
        var next = selected + delta
        while segments.indices.contains(next) {
            if segments[next].isOn {
                choose(next)
                return
            }
            next += delta
        }
    }

    func choose(_ index: Int) {
        guard segments.indices.contains(index), segments[index].isOn, index != selected else { return }
        selected = index
        onChange?(index)
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func accessibilityChildren() -> [Any]? {
        if let cached = accessibilityCache { return cached }
        let elements = segments.indices.map { index -> SegmentElement in
            let element = SegmentElement()
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(segments[index].spoken)
            element.setAccessibilityValue(index == selected ? 1 : 0)
            element.setAccessibilityEnabled(segments[index].isOn)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(rect(of: index))
            element.press = { [weak self] in self?.choose(index) }
            return element
        }
        accessibilityCache = elements
        return elements
    }

    override func layout() {
        super.layout()
        accessibilityCache = nil
    }
}
