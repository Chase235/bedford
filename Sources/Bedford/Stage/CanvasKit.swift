import AppKit
import Design
import QuartzCore

/// The parts every page is built from: the dot grid, icons, containers, chips, the theme swatches and the small
/// buttons. Graphite only; the app is dark.
@MainActor
enum Canvas {
    static let tokens = ColorTokens.graphite
    static let title = RailFonts.font(TypeRoles.title)
    static let section = RailFonts.data
    static let sectionKern = TypeRoles.section.size * TypeRoles.section.tracking
    static let chipHeight: CGFloat = 28
    static let chipPad: CGFloat = 12
    static let chipGap: CGFloat = 8
    static let containerHeader: CGFloat = 44
    static let containerPad: CGFloat = 20

    /// A selection plate or ring gliding to its new place on `relayout`, or cutting under Reduce Motion. A delay holds
    /// it at its old place first, for a stagger.
    static func glide(_ layer: CALayer, to frame: CGRect, reduce: Bool, delay: CFTimeInterval = 0) {
        guard !reduce, layer.frame != .zero, layer.frame != frame else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = frame
            CATransaction.commit()
            return
        }
        let from = layer.presentation()?.frame ?? layer.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = frame
        CATransaction.commit()
        for (key, a, b) in [
            ("position", NSValue(point: CGPoint(x: from.midX, y: from.midY)), NSValue(point: CGPoint(x: frame.midX, y: frame.midY))),
            ("bounds.size", NSValue(size: from.size), NSValue(size: frame.size)),
        ] {
            let spring = CASpringAnimation(perceptualDuration: 0.25, bounce: 0)
            spring.keyPath = key
            spring.fromValue = a
            spring.toValue = b
            spring.duration = spring.settlingDuration
            if delay > 0 {
                spring.beginTime = CACurrentMediaTime() + delay
                spring.fillMode = .backwards
            }
            layer.add(spring, forKey: key)
        }
    }

    /// The same press for a view's own layer, whose sublayers scale about the view's center.
    static func pressView(_ view: NSView, down: Bool, reduce: Bool) {
        guard let layer = view.layer else { return }
        let w = view.bounds.width / 2, h = view.bounds.height / 2
        let to = down
            ? CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-w, -h, 0), CATransform3DMakeScale(0.97, 0.97, 1)), CATransform3DMakeTranslation(w, h, 0))
            : CATransform3DIdentity
        let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = to
        CATransaction.commit()
        guard !reduce else { return }
        let spring = CASpringAnimation(perceptualDuration: 0.18, bounce: 0)
        spring.keyPath = "sublayerTransform"
        spring.fromValue = NSValue(caTransform3D: from)
        spring.toValue = NSValue(caTransform3D: to)
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "press")
    }

    /// A press depresses the face to 0.97 and lets it back on `lift`.
    static func press(_ layer: CALayer, down: Bool, reduce: Bool) {
        let to = down ? CATransform3DMakeScale(0.97, 0.97, 1) : CATransform3DIdentity
        let from = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = to
        CATransaction.commit()
        guard !reduce else { return }
        let spring = CASpringAnimation(perceptualDuration: 0.18, bounce: 0)
        spring.keyPath = "transform"
        spring.fromValue = NSValue(caTransform3D: from)
        spring.toValue = NSValue(caTransform3D: to)
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "press")
    }
}

/// A control on the canvas the keyboard can reach: it takes focus from Tab, draws pli's ring 2 pt outside itself while
/// it holds it, and answers Return, Space and the arrows through `keyed`.
class CanvasControl: NSView {
    let focusRing = CAShapeLayer()
    var ringRadius: CGFloat = 8

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        focusRing.fillColor = nil
        focusRing.lineWidth = 1.5
        focusRing.strokeColor = Canvas.tokens.cg(.text)
        focusRing.isHidden = true
        focusRing.actions = ["hidden": NSNull(), "path": NSNull(), "frame": NSNull(), "position": NSNull(), "bounds": NSNull()]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { !isHidden }
    override var canBecomeKeyView: Bool { !isHidden }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    override func becomeFirstResponder() -> Bool {
        showRing(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        showRing(false)
        return true
    }

    private func showRing(_ on: Bool) {
        if focusRing.superlayer == nil { layer?.addSublayer(focusRing) }
        focusRing.frame = bounds
        focusRing.path = CGPath(
            roundedRect: bounds.insetBy(dx: -2, dy: -2), cornerWidth: ringRadius + 2, cornerHeight: ringRadius + 2, transform: nil)
        focusRing.isHidden = !(on && FocusVisibility.isVisible)
    }

    /// Return or Space presses, and the arrows step. Returns false for a key the control does not take.
    func keyed(_ key: UInt16) -> Bool { false }

    override func keyDown(with event: NSEvent) {
        let blocked: NSEvent.ModifierFlags = [.command, .control, .option]
        if event.modifierFlags.isDisjoint(with: blocked), keyed(event.keyCode) { return }
        super.keyDown(with: event)
    }
}

/// pli's dot grid: 1.5 pt dots on a 16 pt pitch in `grid`, on `bg`, counted from the top left. It takes no clicks.
final class DotGridView: NSView {
    private let grid = QuietLayer()
    var scale: CGFloat = 2 { didSet { if scale != oldValue { rebuild() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        grid.isOpaque = true
        layer?.addSublayer(grid)
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        grid.frame = bounds
    }

    /// One pitch square with a dot at its middle, which the compositor repeats, so a resize redraws nothing.
    private func rebuild() {
        let pitch: CGFloat = 16, dot = 1.5 * scale
        let side = max(1, Int((pitch * scale).rounded()))
        guard let ctx = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        ctx.setFillColor(Canvas.tokens.bg.cgColor())
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.setFillColor(Canvas.tokens.grid.cgColor())
        let middle = CGFloat(side) / 2
        ctx.fillEllipse(in: CGRect(x: middle - dot / 2, y: middle - dot / 2, width: dot, height: dot))
        guard let tile = ctx.makeImage() else { return }
        grid.contentsScale = scale
        grid.backgroundColor = NSColor(patternImage: NSImage(cgImage: tile, size: NSSize(width: pitch, height: pitch))).cgColor
    }
}

/// A Phosphor icon drawn at `size` points in one color.
final class IconLayer: CAShapeLayer {
    override func action(forKey event: String) -> (any CAAction)? { NSNull() }

    func set(_ icon: Icon, size: CGFloat, color: CGColor) {
        var scale = CGAffineTransform(scaleX: size / Icon.box, y: size / Icon.box)
        path = icon.path.copy(using: &scale)
        fillColor = color
        bounds = CGRect(x: 0, y: 0, width: size, height: size)
    }
}

/// A container: the surface, a hairline, the rest shadow, a capitalized label with its count, an optional hint at the
/// right, and a rule under the header.
final class ContainerLayer: QuietLayer {
    let card = RestCard()
    private let label = TextLayer()
    private let count = TextLayer()
    private let hint = TextLayer()
    private let rule = QuietLayer()
    var showsHeader = true

    override init() {
        super.init()
        for layer in [card, label, count, hint, rule] as [CALayer] { addSublayer(layer) }
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(frame: CGRect, title: String?, count number: String? = nil, hint text: String? = nil, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.frame = frame
        card.frame = bounds
        card.update(size: frame.size, appearance: .graphite)
        let tokens = Canvas.tokens
        let mid = Canvas.containerHeader / 2
        let pad = Canvas.containerPad
        label.isHidden = title == nil
        count.isHidden = title == nil || number == nil
        hint.isHidden = text == nil
        rule.isHidden = title == nil && !showsHeader
        if let title {
            let upper = title.uppercased()
            label.set(upper, font: Canvas.section, color: tokens.cg(.textFaint), kern: Canvas.sectionKern, scale: scale)
            let width = RailFonts.width(upper, font: Canvas.section, kern: Canvas.sectionKern)
            label.place(x: pad, centerY: mid, width: width)
            if let number {
                count.set(number, font: Canvas.section, color: tokens.cg(.textFaint), scale: scale)
                count.place(x: pad + width + 10, centerY: mid, width: RailFonts.width(number, font: Canvas.section))
            }
        }
        if let text {
            let width = RailFonts.width(text, font: Canvas.section)
            hint.set(text, font: Canvas.section, color: tokens.cg(.textFaint), alignment: .right, scale: scale)
            hint.place(x: frame.width - pad - width, centerY: mid, width: width)
        }
        rule.backgroundColor = tokens.cg(.hairline)
        rule.frame = CGRect(x: pad, y: Canvas.containerHeader - 1, width: max(0, frame.width - 2 * pad), height: 1)
    }
}

/// A row of chips with one selected. The selection plate glides between chips; the content it chooses cuts.
final class ChipBar: CanvasControl {
    struct Chip: Equatable {
        var title: String
        var count: String?
    }

    var chips: [Chip] = [] { didSet { if chips != oldValue { rebuild() } } }
    var selected = 0 { didSet { if selected != oldValue { place(animated: true) } } }
    var onSelect: ((Int) -> Void)?
    var reduceMotion = false
    var scale: CGFloat = 2 { didSet { if scale != oldValue { rebuild() } } }

    private let content = QuietLayer()
    private let plate = QuietLayer()
    private var labels: [TextLayer] = []
    private var counts: [TextLayer] = []
    private(set) var frames: [CGRect] = []
    private var pressed: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        ringRadius = Canvas.chipHeight / 2
        layer?.addSublayer(content)
        content.addSublayer(plate)
        plate.cornerRadius = Canvas.chipHeight / 2
        plate.backgroundColor = Canvas.tokens.cg(.surfaceRaised)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var fittingWidth: CGFloat { frames.last.map(\.maxX) ?? 0 }

    private func rebuild() {
        labels.forEach { $0.removeFromSuperlayer() }
        counts.forEach { $0.removeFromSuperlayer() }
        labels = []
        counts = []
        frames = []
        var x: CGFloat = 0
        for chip in chips {
            let titleWidth = RailFonts.width(chip.title, font: RailFonts.name)
            let countWidth = chip.count.map { RailFonts.width($0, font: RailFonts.data) } ?? 0
            let width = Canvas.chipPad * 2 + titleWidth + (chip.count == nil ? 0 : 6 + countWidth)
            frames.append(CGRect(x: x, y: 0, width: width, height: Canvas.chipHeight))
            let label = TextLayer(), count = TextLayer()
            content.addSublayer(label)
            content.addSublayer(count)
            labels.append(label)
            counts.append(count)
            x += width + Canvas.chipGap
        }
        place(animated: false)
    }

    private func place(animated: Bool) {
        let tokens = Canvas.tokens
        content.frame = bounds
        for (index, chip) in chips.enumerated() {
            let f = frames[index]
            let on = index == selected
            labels[index].set(chip.title, font: RailFonts.name, color: tokens.cg(on ? .text : .textDim), scale: scale)
            let titleWidth = RailFonts.width(chip.title, font: RailFonts.name)
            labels[index].place(x: f.minX + Canvas.chipPad, centerY: f.midY, width: titleWidth)
            counts[index].isHidden = chip.count == nil
            if let number = chip.count {
                counts[index].set(number, font: RailFonts.data, color: tokens.cg(.textFaint), scale: scale)
                counts[index].place(x: f.minX + Canvas.chipPad + titleWidth + 6, centerY: f.midY, width: RailFonts.width(number, font: RailFonts.data))
            }
        }
        plate.isHidden = frames.isEmpty
        if frames.indices.contains(selected) { Canvas.glide(plate, to: frames[selected], reduce: reduceMotion || !animated) }
    }

    override func layout() {
        super.layout()
        content.frame = bounds
    }

    private func index(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return frames.firstIndex { $0.insetBy(dx: -2, dy: -4).contains(point) }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = index(at: event)
        if pressed != nil { Canvas.press(content, down: true, reduce: reduceMotion) }
    }

    override func mouseUp(with event: NSEvent) {
        Canvas.press(content, down: false, reduce: reduceMotion)
        defer { pressed = nil }
        guard let hit = index(at: event), hit == pressed else { return }
        if hit != selected {
            selected = hit
            onSelect?(hit)
        }
    }

    override func keyed(_ key: UInt16) -> Bool {
        switch key {
        case 123: step(-1)
        case 124: step(1)
        default: return false
        }
        return true
    }

    func step(_ by: Int) {
        guard !chips.isEmpty else { return }
        let next = min(max(0, selected + by), chips.count - 1)
        guard next != selected else { return }
        selected = next
        onSelect?(next)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .tabGroup }
    override func accessibilityValue() -> Any? { chips.indices.contains(selected) ? chips[selected].title : nil }
    override func accessibilityChildren() -> [Any]? {
        chips.enumerated().map { index, chip in
            let element = PressElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(chip.count.map { chip.title + ", " + $0 } ?? chip.title)
            element.setAccessibilityValue(index == selected ? 1 : 0)
            element.setAccessibilityFrameInParentSpace(frames.indices.contains(index) ? frames[index] : .zero)
            element.press = { [weak self] in
                guard let self, index != selected else { return }
                selected = index
                onSelect?(index)
            }
            return element
        }
    }
}

/// An accessibility element that runs a closure when VoiceOver presses it.
final class PressElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool {
        press?()
        return true
    }
}

/// The board's four themes as swatches, the chosen one ringed. The ring glides to a new choice.
final class ThemeSwatches: CanvasControl {
    var theme: BoardTheme = .green { didSet { if theme != oldValue { placeRing(animated: glides) } } }
    /// Off while another board's theme is being shown, so only a choice on this board glides.
    var glides = true
    var onChoose: ((BoardTheme) -> Void)?
    var reduceMotion = false
    static let cell: CGFloat = 28
    static let gap: CGFloat = 4
    static let pad: CGFloat = 4

    static var size: CGSize {
        let n = CGFloat(BoardTheme.allCases.count)
        return CGSize(width: 2 * pad + n * cell + (n - 1) * gap, height: 2 * pad + cell)
    }

    private let outline = QuietLayer()
    private let ring = QuietLayer()
    private var swatches: [QuietLayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        ringRadius = 10
        outline.cornerRadius = 10
        outline.borderWidth = 1
        outline.borderColor = Canvas.tokens.cg(.hairlineActive)
        layer?.addSublayer(outline)
        ring.cornerRadius = 7
        ring.borderWidth = 1.5
        ring.borderColor = Canvas.tokens.cg(.text)
        ring.backgroundColor = Canvas.tokens.cg(.surfaceRaised)
        layer?.addSublayer(ring)
        for theme in BoardTheme.allCases {
            let colors = theme.colors
            let swatch = QuietLayer()
            swatch.cornerRadius = 5
            swatch.masksToBounds = true
            swatch.backgroundColor = colors.matte.cgColor()
            let field = QuietLayer()
            field.frame = CGRect(x: 4, y: 4, width: 12, height: 12)
            field.backgroundColor = colors.squareLight.cgColor()
            field.cornerRadius = 1.5
            field.masksToBounds = true
            for (x, y) in [(0.0, 6.0), (6.0, 0.0)] {
                let dark = QuietLayer()
                dark.frame = CGRect(x: x, y: y, width: 6, height: 6)
                dark.backgroundColor = colors.squareDark.cgColor()
                field.addSublayer(dark)
            }
            swatch.addSublayer(field)
            layer?.addSublayer(swatch)
            swatches.append(swatch)
        }
        toolTip = "Board theme, Option-T"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private var cellSide: CGFloat { max(16, min(Self.cell, bounds.height - 2 * Self.pad)) }

    private func cellFrame(_ index: Int) -> CGRect {
        CGRect(x: Self.pad + CGFloat(index) * (cellSide + Self.gap), y: Self.pad, width: cellSide, height: cellSide)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let count = CGFloat(BoardTheme.allCases.count)
        outline.frame = CGRect(x: 0, y: 0, width: 2 * Self.pad + count * cellSide + (count - 1) * Self.gap, height: cellSide + 2 * Self.pad)
        for (index, swatch) in swatches.enumerated() { swatch.frame = cellFrame(index).insetBy(dx: 4, dy: 4) }
        CATransaction.commit()
        placeRing(animated: false)
    }

    private func placeRing(animated: Bool) {
        guard let index = BoardTheme.allCases.firstIndex(of: theme) else { return }
        Canvas.glide(ring, to: cellFrame(index), reduce: reduceMotion || !animated)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = BoardTheme.allCases.indices.first(where: { cellFrame($0).contains(point) }) else { return }
        choose(BoardTheme.allCases[index])
    }

    override func keyed(_ key: UInt16) -> Bool {
        let all = BoardTheme.allCases
        guard let index = all.firstIndex(of: theme) else { return false }
        switch key {
        case 123: choose(all[max(0, index - 1)])
        case 124: choose(all[min(all.count - 1, index + 1)])
        default: return false
        }
        return true
    }

    private func choose(_ chosen: BoardTheme) {
        guard chosen != theme else { return }
        theme = chosen
        onChoose?(chosen)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioGroup }
    override func accessibilityLabel() -> String? { "Board theme" }
    override func accessibilityValue() -> Any? { theme.name }
    override func accessibilityChildren() -> [Any]? {
        BoardTheme.allCases.enumerated().map { index, option in
            let element = PressElement()
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.radioButton)
            element.setAccessibilityLabel(option.name)
            element.setAccessibilityValue(option == theme ? 1 : 0)
            element.setAccessibilityFrameInParentSpace(cellFrame(index))
            element.press = { [weak self] in self?.choose(option) }
            return element
        }
    }
}

/// A small control on the canvas: an icon, an optional label and key, an outline or none. It depresses on press.
final class CanvasButton: CanvasControl {
    enum Style { case outline, plain, field }

    var onPress: (() -> Void)?
    var reduceMotion = false
    private let face = QuietLayer()
    private let icon = IconLayer()
    private let label = TextLayer()
    private let key = TextLayer()
    private let style: Style
    private var hovering = false { didSet { if hovering != oldValue { paint() } } }
    private var spec: (icon: Icon?, title: String?, key: String?) = (nil, nil, nil)
    var scale: CGFloat = 2

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        layer?.addSublayer(face)
        for sub in [icon, label, key] as [CALayer] { face.addSublayer(sub) }
        face.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func set(icon: Icon?, title: String?, key: String? = nil, tip: String? = nil) {
        spec = (icon, title, key)
        toolTip = tip
        setAccessibilityLabel(title ?? tip)
        needsLayout = true
    }

    var fittingWidth: CGFloat {
        var width: CGFloat = spec.icon == nil ? 14 : 34
        if let title = spec.title { width += RailFonts.width(title, font: RailFonts.name) + 14 }
        if let key = spec.key { width += RailFonts.width(key, font: RailFonts.data) + 14 }
        return spec.title == nil && spec.key == nil ? 32 : width
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.frame = bounds
        face.cornerRadius = style == .field ? bounds.height / 2 : 8
        ringRadius = face.cornerRadius
        let tokens = Canvas.tokens
        let color = tokens.cg(style == .field ? .textFaint : .text)
        var x: CGFloat = spec.title == nil && spec.key == nil ? (bounds.width - 18) / 2 : 12
        if let glyph = spec.icon {
            let size: CGFloat = style == .field ? 16 : 18
            icon.set(glyph, size: size, color: style == .plain && spec.title == nil ? tokens.cg(.textDim) : color)
            icon.position = CGPoint(x: x + size / 2, y: bounds.midY)
            x += size + 8
        }
        icon.isHidden = spec.icon == nil
        label.isHidden = spec.title == nil
        if let title = spec.title {
            label.set(title, font: RailFonts.name, color: color, scale: scale)
            label.place(x: x, centerY: bounds.midY, width: RailFonts.width(title, font: RailFonts.name))
        }
        key.isHidden = spec.key == nil
        if let text = spec.key {
            let width = RailFonts.width(text, font: RailFonts.data)
            key.set(text, font: RailFonts.data, color: tokens.cg(.textFaint), alignment: .right, scale: scale)
            key.place(x: bounds.width - 14 - width, centerY: bounds.midY, width: width)
        }
        CATransaction.commit()
        paint()
    }

    private func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tokens = Canvas.tokens
        face.borderWidth = style == .plain ? 0 : 1
        face.borderColor = tokens.cg(.hairlineActive)
        face.backgroundColor = hovering ? tokens.cg(.rowHover) : nil
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) { Canvas.press(face, down: true, reduce: reduceMotion) }

    override func mouseUp(with event: NSEvent) {
        Canvas.press(face, down: false, reduce: reduceMotion)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }

    override func keyed(_ key: UInt16) -> Bool {
        guard key == 36 || key == 76 || key == 49 else { return false }
        onPress?()
        return true
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}

extension CanvasControl: FocusRingHost {
    func focusVisibilityChanged() { showRing(window?.firstResponder === self) }
}
