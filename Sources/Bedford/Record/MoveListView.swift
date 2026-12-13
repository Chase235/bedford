import AppKit
import Design

private final class MoveElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }
}

/// The move list: figures in mono, two columns to a move after the number, the current move on a raised band, and a click
/// on a move steps to it. One area over the visible rect tracks the pointer and hit-tests the moves, so a move added
/// after the last layout still takes hover.
final class MoveListContent: OverlayView {
    var ink = OverlayInk() { didSet { if ink != oldValue { needsDisplay = true } } }
    var geometry = MoveListLayout(rows: [], width: 0, currentPly: 0) {
        didSet {
            guard geometry != oldValue else { return }
            needsDisplay = true
            hovered = nil
            accessibilityCache = nil
            needsLayout = true
            window?.invalidateCursorRects(for: self)
        }
    }
    var emptyText = ""
    var onSelect: ((Int) -> Void)?
    private var hovered: Int?
    private var accessibilityCache: [NSAccessibilityElement]?

    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { track(event) }

    override func mouseMoved(with event: NSEvent) { track(event) }

    override func mouseExited(with event: NSEvent) { setHovered(nil) }

    private func track(_ event: NSEvent) {
        setHovered(geometry.ply(at: convert(event.locationInWindow, from: nil)))
    }

    private func setHovered(_ ply: Int?) {
        guard ply != hovered else { return }
        for old in [hovered, ply] {
            if let old, let cell = geometry.cells.first(where: { $0.ply == old }) { setNeedsDisplay(cell.rect) }
        }
        hovered = ply
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let ply = geometry.ply(at: point) { onSelect?(ply) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !geometry.lines.isEmpty else {
            let box = CGRect(x: RecordMetrics.listInset, y: 0, width: bounds.width - 2 * RecordMetrics.listInset, height: bounds.height)
            ink.drawWrapped(emptyText, role: OverlayRoles.labelDim, in: CGRect(x: box.minX, y: RecordMetrics.listInset, width: box.width, height: box.height))
            return
        }
        guard let visible = geometry.visibleRange(minY: dirtyRect.minY, maxY: dirtyRect.maxY) else { return }
        if let band = geometry.band {
            let shape = NSBezierPath(
                roundedRect: band.insetBy(dx: 0.5, dy: 0.5), xRadius: RecordMetrics.bandRadius, yRadius: RecordMetrics.bandRadius)
            ink.ns(.surfaceRaised).setFill()
            shape.fill()
            shape.lineWidth = OverlayMetrics.hairline
            ink.ns(.hairlineActive).setStroke()
            shape.stroke()
        }
        if let hovered, hovered != geometry.currentPly, let cell = geometry.cells.first(where: { $0.ply == hovered }) {
            ink.ns(.rowHover).setFill()
            NSBezierPath(
                roundedRect: cell.rect.insetBy(dx: RecordMetrics.bandInset, dy: RecordMetrics.bandInset),
                xRadius: RecordMetrics.bandRadius, yRadius: RecordMetrics.bandRadius
            ).fill()
        }
        for index in visible {
            guard let row = geometry.row(index) else {
                ink.drawLine(MoveListLayout.label, role: OverlayRoles.data, in: geometry.labelRect(index), color: .textFaint)
                continue
            }
            ink.drawLine("\(row.number).", role: OverlayRoles.data, in: geometry.numberRect(index), color: .textFaint)
            let pad = RecordMetrics.bandInset + OverlayMetrics.paletteListInset
            if let text = row.white {
                ink.drawLine(
                    text, role: OverlayRoles.dataText, in: geometry.whiteRect(index).insetBy(dx: pad, dy: 0),
                    color: geometry.isTried(row.whitePly) ? .textFaint : .text)
            } else {
                ink.drawLine("..", role: OverlayRoles.data, in: geometry.whiteRect(index).insetBy(dx: pad, dy: 0), color: .textFaint)
            }
            if let text = row.black {
                ink.drawLine(
                    text, role: OverlayRoles.dataText, in: geometry.blackRect(index).insetBy(dx: pad, dy: 0),
                    color: geometry.isTried(row.blackPly) ? .textFaint : .text)
            }
        }
    }

    override func accessibilityChildren() -> [Any]? {
        if let accessibilityCache { return accessibilityCache }
        var elements: [NSAccessibilityElement] = []
        var labelled = false
        for cell in geometry.cells {
            if !labelled, geometry.isTried(cell.ply), let index = geometry.labelIndex {
                elements.append(labelElement(index))
                labelled = true
            }
            let element = MoveElement()
            let row = geometry.row(geometry.rowIndex(ofPly: cell.ply) ?? -1)
            let side = row?.whitePly == cell.ply ? "White" : "Black"
            element.setAccessibilityRole(.button)
            let kind = geometry.isTried(cell.ply) ? "Beta move" : "Move"
            element.setAccessibilityLabel("\(kind) \(row?.number ?? 0), \(side), \(cell.text)")
            element.setAccessibilityValue(cell.ply == geometry.currentPly ? "Current move" : nil)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(cell.rect)
            element.press = { [weak self] in self?.onSelect?(cell.ply) }
            elements.append(element)
        }
        accessibilityCache = elements
        return elements
    }

    private func labelElement(_ index: Int) -> NSAccessibilityElement {
        let element = NSAccessibilityElement()
        element.setAccessibilityRole(.staticText)
        element.setAccessibilityLabel("Beta moves, not played")
        element.setAccessibilityParent(self)
        element.setAccessibilityFrameInParentSpace(geometry.labelRect(index))
        return element
    }
}

final class MoveListView: NSScrollView {
    let content = MoveListContent(frame: .zero)
    var ink = OverlayInk() { didSet { content.ink = ink } }
    private(set) var rows: [MoveRow] = []
    private(set) var currentPly = 0
    private(set) var triedFromPly = Int.max

    var onSelect: ((Int) -> Void)? {
        get { content.onSelect }
        set { content.onSelect = newValue }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = false
        hasHorizontalScroller = false
        borderType = .noBorder
        documentView = content
        contentView.drawsBackground = false
        setAccessibilityRole(.list)
        setAccessibilityLabel("Moves")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var emptyText: String {
        get { content.emptyText }
        set { content.emptyText = newValue; content.needsDisplay = true }
    }

    var geometry: MoveListLayout { content.geometry }
    var scrollOffset: CGFloat { contentView.bounds.minY }
    var viewport: CGFloat { contentView.bounds.height }

    func update(rows: [MoveRow], currentPly: Int, triedFromPly: Int = .max) {
        self.rows = rows
        self.currentPly = currentPly
        self.triedFromPly = triedFromPly
        relayout()
    }

    override func layout() {
        super.layout()
        relayout()
    }

    private func relayout() {
        let width = contentSize.width
        guard width > 0 else { return }
        let next = MoveListLayout(rows: rows, width: width, currentPly: currentPly, triedFromPly: triedFromPly)
        content.setFrameSize(NSSize(width: width, height: max(next.contentHeight, contentSize.height)))
        content.geometry = next
        let offset = next.scrollOffset(from: scrollOffset, viewport: contentSize.height)
        if abs(offset - scrollOffset) > 0.5 {
            contentView.scroll(to: NSPoint(x: 0, y: offset))
            reflectScrolledClipView(contentView)
        }
    }
}
