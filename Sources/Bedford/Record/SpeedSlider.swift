import AppKit
import Design

/// Watch's speed slider. It rests on the stops of the scale in use, which are powers of two for a game with clocks and a
/// halving wait for a game without. It is a slider to VoiceOver, with its value in words.
final class SpeedSlider: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    private(set) var stops: Int
    private(set) var position: Double
    var valueWords: String { didSet { setAccessibilityValueDescription(valueWords) } }
    var onChange: ((Double) -> Void)?
    private var isDragging = false

    init(stops: Int, position: Double, valueWords: String, label: String = "Speed") {
        self.stops = max(2, stops)
        self.position = position
        self.valueWords = valueWords
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(label)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
        setAccessibilityValueDescription(valueWords)
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    func set(stops: Int, position: Double) {
        self.stops = max(2, stops)
        if !isDragging { self.position = position }
        needsDisplay = true
    }

    var index: Int { Int((position * Double(stops - 1)).rounded()) }

    private var thumbSide: CGFloat { OverlayMetrics.paletteRowText - 2 }
    private var track: CGRect {
        CGRect(x: thumbSide / 2, y: bounds.midY, width: max(0, bounds.width - thumbSide), height: 0)
    }

    func x(forIndex index: Int) -> CGFloat {
        track.minX + track.width * CGFloat(index) / CGFloat(stops - 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let y = bounds.midY
        ink.ns(.hairlineActive).setFill()
        NSBezierPath(rect: CGRect(x: track.minX, y: y - 0.5, width: track.width, height: OverlayMetrics.hairline)).fill()
        let tick = OverlayMetrics.paletteRowGap + 2
        ink.ns(.textFaint).setFill()
        for stop in 0..<stops {
            NSBezierPath(rect: CGRect(x: x(forIndex: stop) - 0.5, y: y - tick - 4, width: OverlayMetrics.hairline, height: tick)).fill()
        }
        let thumb = CGRect(x: x(forIndex: index) - thumbSide / 2, y: y - thumbSide / 2, width: thumbSide, height: thumbSide)
        let disc = NSBezierPath(ovalIn: thumb)
        ink.ns(.text).setFill()
        disc.fill()
        if window?.firstResponder === self, FocusVisibility.isVisible { ink.strokeFocusRing(around: thumb, radius: thumbSide / 2) }
    }

    private func move(to x: CGFloat) {
        guard track.width > 0 else { return }
        let raw = Double((x - track.minX) / track.width)
        let snapped = (min(max(raw, 0), 1) * Double(stops - 1)).rounded() / Double(stops - 1)
        guard snapped != position else { return }
        position = snapped
        needsDisplay = true
        onChange?(snapped)
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        move(to: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        move(to: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
    }

    func step(_ delta: Int) {
        let next = min(max(index + delta, 0), stops - 1)
        guard next != index else { return }
        position = Double(next) / Double(stops - 1)
        needsDisplay = true
        onChange?(position)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: step(-1)
        case 124, 126: step(1)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityValue() -> Any? { NSNumber(value: position) }
    override func accessibilityPerformIncrement() -> Bool { step(1); return true }
    override func accessibilityPerformDecrement() -> Bool { step(-1); return true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }
}
