import AppKit
import Design
import QuartzCore

/// Sizes the Design target does not carry. They are pli's own (SPEC 11 and 15.3), kept here under pli's names so the
/// rail and the overview read from one place.
enum RailMetrics {
    static let padding: CGFloat = 16
    static let rowInset: CGFloat = 8
    static let rowHeight: CGFloat = 46
    static let rowPitch: CGFloat = 48
    static let rowRadius: CGFloat = 8
    static let firstLine: CGFloat = 15
    static let secondLine: CGFloat = 32
    static let markGap: CGFloat = 7
    static let nameGap: CGFloat = 8
    static let markDiameter: CGFloat = 7
    static let idleDiameter: CGFloat = 5
    static let markStroke: CGFloat = 1.5
    static let dash = CGSize(width: 7, height: 1.5)
    static let switchHeight: CGFloat = 30
    static let switchGap: CGFloat = 12
    static let switchRadius: CGFloat = 8
    static let segmentHeight: CGFloat = 24
    static let segmentRadius: CGFloat = 6
    static let listGap: CGFloat = 16
    static let actionRow: CGFloat = 30
    static let routeRow: CGFloat = 32
    static let routeGap: CGFloat = 2
    static let routesGap: CGFloat = 14
    static let activeHeader: CGFloat = 24
    static let focusRing: CGFloat = 1.5
    static let scrollMark: CGFloat = 3
    static let hairline: CGFloat = 1

    /// Bedford's own: a group label's line, the gap above a group, the answer buttons of a challenge, and the foot.
    static let headerHeight: CGFloat = 24
    static let groupGap: CGFloat = 8
    static let buttonHeight: CGFloat = 24
    static let buttonPad: CGFloat = 20
    static let buttonGap: CGFloat = 8
    static let challengeExtra: CGFloat = 34
    /// What an armed challenge adds: its second line takes a second line.
    static let armedExtra: CGFloat = 14
    static let footPad: CGFloat = 12
    static let footLine: CGFloat = 20
    /// The settings gear at the right of the account line, and the pad around it that makes its hit area 32 points.
    static let gearSize: CGFloat = 18
    static let gearPad: CGFloat = 7
    static let noteLine: CGFloat = 14
    static let messageGap: CGFloat = 8
    static let messageLine: CGFloat = 26

    /// The overview.
    static let tileGap: CGFloat = 20
    static let captionGap: CGFloat = 6
    static let captionHeight: CGFloat = 18
    /// The overview shrinks its small square to avoid scrolling only while the square stays at least this many points.
    static let shrinkFloor = 16
}

/// One line of text that never animates. It sizes itself to its face so a caller can center it on a line.
final class TextLayer: CATextLayer {
    private(set) var lineHeight: CGFloat = 0
    private var key: Key?

    private struct Key: Equatable {
        var text: String
        var font: String
        var size: CGFloat
        var color: CGColor
        var kern: CGFloat
        var alignment: CATextLayerAlignmentMode
        var truncation: CATextLayerTruncationMode
        var wraps: Bool
        var scale: CGFloat
    }

    override init() {
        super.init()
        isWrapped = false
        truncationMode = .end
        allowsFontSubpixelQuantization = true
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func action(forKey event: String) -> (any CAAction)? { nil }

    func set(
        _ text: String, font: NSFont, color: CGColor, kern: CGFloat = 0, alignment: CATextLayerAlignmentMode = .left,
        truncation: CATextLayerTruncationMode = .end, wraps: Bool = false, scale: CGFloat
    ) {
        let next = Key(
            text: text, font: font.fontName, size: font.pointSize, color: color, kern: kern, alignment: alignment,
            truncation: truncation, wraps: wraps, scale: scale)
        guard next != key else { return }
        key = next
        if kern != 0 {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(kCTKernAttributeName as String): kern,
            ]
            string = NSAttributedString(string: text, attributes: attributes)
        } else {
            self.font = font
            fontSize = font.pointSize
            foregroundColor = color
            string = text
        }
        alignmentMode = alignment
        truncationMode = wraps ? .none : truncation
        isWrapped = wraps
        contentsScale = scale
        lineHeight = (font.ascender - font.descender + font.leading).rounded(.up)
    }

    func place(x: CGFloat, centerY: CGFloat, width: CGFloat) {
        frame = CGRect(x: x, y: (centerY - lineHeight / 2).rounded(), width: max(0, width), height: lineHeight)
    }

    /// A wrapped block from the top of `y`.
    func block(x: CGFloat, y: CGFloat, width: CGFloat, lines: Int) {
        frame = CGRect(x: x, y: y, width: max(0, width), height: lineHeight * CGFloat(max(1, lines)))
    }
}

/// The faces of spec/03, made once.
@MainActor
enum RailFonts {
    static func font(_ role: TypeRole) -> NSFont {
        switch role.face {
        case .sfPro: return NSFont.systemFont(ofSize: role.size)
        case .sfMono: return NSFont.monospacedSystemFont(ofSize: role.size, weight: .regular)
        case .newYork:
            let base = NSFont.systemFont(ofSize: role.size)
            let serif = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
            return NSFont(descriptor: serif, size: role.size) ?? base
        }
    }

    static let name = font(TypeRoles.name)
    static let label = font(TypeRoles.label)
    static let labelKern = TypeRoles.label.size * TypeRoles.label.tracking
    static let data = font(TypeRoles.data)
    static let display = font(TypeRoles.display)

    static func width(_ text: String, font: NSFont, kern: CGFloat = 0) -> CGFloat {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if kern != 0 { attributes[.kern] = kern }
        return NSAttributedString(string: text, attributes: attributes).size().width.rounded(.up)
    }

    /// How many lines `text` takes in `font` once wrapped to `width`.
    static func lines(_ text: String, font: NSFont, width: CGFloat) -> Int {
        guard width > 0, !text.isEmpty else { return 1 }
        let rect = NSAttributedString(string: text, attributes: [.font: font]).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let line = (font.ascender - font.descender + font.leading).rounded(.up)
        return max(1, Int((rect.height / line).rounded(.up)))
    }
}

/// Tokens as Core Graphics colors, per palette.
struct RailPalette {
    let appearance: Design.Appearance
    let tokens: ColorTokens

    init(_ appearance: Design.Appearance) {
        self.appearance = appearance
        tokens = appearance.colors
    }

    subscript(token: ColorToken) -> CGColor { tokens[token].cgColor() }
}

/// The four marks of spec/02 as outlines that morph into one another: an outer and an inner outline, each four cubic
/// quarters, filled even-odd. Dots and the dash close their inner outline to a point.
enum MarkShape {
    static func token(_ mark: StateMark) -> ColorToken {
        switch mark {
        case .filledDot, .ring: .text
        case .smallDot, .dash: .textDim
        }
    }

    static func path(_ mark: StateMark, center: CGPoint) -> CGPath {
        let size = RailMetrics.markDiameter
        let path = CGMutablePath()
        switch mark {
        case .filledDot:
            circle(path, center, diameter: size)
            circle(path, center, diameter: 0)
        case .ring:
            circle(path, center, diameter: size)
            circle(path, center, diameter: size - 2 * RailMetrics.markStroke)
        case .smallDot:
            circle(path, center, diameter: RailMetrics.idleDiameter)
            circle(path, center, diameter: 0)
        case .dash:
            bar(path, center, size: RailMetrics.dash)
            circle(path, center, diameter: 0)
        }
        return path
    }

    private static func circle(_ path: CGMutablePath, _ center: CGPoint, diameter: CGFloat) {
        let r = diameter / 2, k = 0.5522847498 * r
        let angles: [CGFloat] = [0.25, 0.75, 1.25, 1.75, 2.25].map { $0 * .pi }
        func point(_ a: CGFloat) -> CGPoint { CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a)) }
        func tangent(_ a: CGFloat) -> CGPoint { CGPoint(x: -sin(a) * k, y: cos(a) * k) }
        path.move(to: point(angles[0]))
        for (a0, a1) in zip(angles, angles.dropFirst()) {
            let p0 = point(a0), p3 = point(a1), t0 = tangent(a0), t1 = tangent(a1)
            path.addCurve(
                to: p3, control1: CGPoint(x: p0.x + t0.x, y: p0.y + t0.y), control2: CGPoint(x: p3.x - t1.x, y: p3.y - t1.y))
        }
        path.closeSubpath()
    }

    private static func bar(_ path: CGMutablePath, _ center: CGPoint, size: CGSize) {
        let w = size.width / 2, h = size.height / 2
        let corners = [(w, h), (-w, h), (-w, -h), (w, -h), (w, h)].map { CGPoint(x: center.x + $0.0, y: center.y + $0.1) }
        path.move(to: corners[0])
        for (p0, p3) in zip(corners, corners.dropFirst()) {
            let third = CGPoint(x: (p3.x - p0.x) / 3, y: (p3.y - p0.y) / 3)
            path.addCurve(
                to: p3, control1: CGPoint(x: p0.x + third.x, y: p0.y + third.y),
                control2: CGPoint(x: p3.x - third.x, y: p3.y - third.y))
        }
        path.closeSubpath()
    }
}

/// A state mark centered in its bounds. A change of form runs the `mark` transition once and nothing loops.
final class MarkLayer: CALayer {
    private(set) var mark: StateMark
    private let shape = QuietShapeLayer()
    private var appearance: Design.Appearance = .graphite

    init(mark: StateMark) {
        self.mark = mark
        super.init()
        shape.fillRule = .evenOdd
        addSublayer(shape)
        bounds = CGRect(x: 0, y: 0, width: RailMetrics.markDiameter, height: RailMetrics.markDiameter)
        land()
    }

    override init(layer: Any) {
        let model = layer as? MarkLayer
        mark = model?.mark ?? .smallDot
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func action(forKey event: String) -> (any CAAction)? { nil }

    func set(_ mark: StateMark, appearance: Design.Appearance, animated: Bool) {
        guard mark != self.mark || appearance != self.appearance else { return }
        let running = shape.animation(forKey: "path") != nil
        let from = (path: shape.path, fill: shape.fillColor)
        let formChanged = mark != self.mark
        self.mark = mark
        self.appearance = appearance
        land()
        guard animated, formChanged, !running, from.path != nil else { return }
        let curve = Motion.markCurve
        for (key, value) in [("path", from.path as Any?), ("fillColor", from.fill as Any?)] {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = value
            animation.duration = Motion.markDuration
            animation.timingFunction = CAMediaTimingFunction(controlPoints: curve.x1, curve.y1, curve.x2, curve.y2)
            shape.add(animation, forKey: key)
        }
    }

    private func land() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.removeAllAnimations()
        shape.frame = bounds
        shape.path = MarkShape.path(mark, center: CGPoint(x: bounds.midX - bounds.minX, y: bounds.midY - bounds.minY))
        shape.fillColor = appearance.colors[MarkShape.token(mark)].cgColor()
        CATransaction.commit()
    }
}

/// The card both panels stand on: rest elevation from Depth, a hairline, and the 1 pt highlight along the top edge.
/// Every shadow comes from an explicit outline, never from layer alpha, and nothing is rasterized.
final class RestCard: QuietLayer {
    private var plates: [QuietLayer] = []
    private let fill = QuietLayer()
    private let hairline = QuietLayer()
    private let highlight = QuietShapeLayer()
    private var laidOut: (CGSize, Design.Appearance)?

    override init() {
        super.init()
        masksToBounds = false
        for layer in [fill, hairline] {
            layer.cornerRadius = Metrics.cardRadius
            layer.cornerCurve = .continuous
        }
        hairline.borderWidth = RailMetrics.hairline
        highlight.fillColor = nil
        highlight.lineWidth = RailMetrics.hairline
        addSublayer(fill)
        addSublayer(hairline)
        addSublayer(highlight)
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(size: CGSize, appearance: Design.Appearance) {
        guard laidOut?.0 != size || laidOut?.1 != appearance else { return }
        laidOut = (size, appearance)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let tokens = appearance.colors
        let local = CGRect(origin: .zero, size: size)
        let shadows = Depth.rest(appearance)
        while plates.count < shadows.count {
            let plate = QuietLayer()
            insertSublayer(plate, at: UInt32(plates.count))
            plates.append(plate)
        }
        let outline = CGPath(
            roundedRect: local, cornerWidth: Metrics.cardRadius, cornerHeight: Metrics.cardRadius, transform: nil)
        for (plate, shadow) in zip(plates, shadows) {
            plate.frame = local
            plate.shadowPath = outline
            plate.shadowColor = Depth.ink(appearance).cgColor()
            plate.shadowOpacity = Float(shadow.alpha)
            plate.shadowRadius = shadow.blur / 2
            plate.shadowOffset = CGSize(width: 0, height: shadow.offsetY)
        }
        fill.frame = local
        fill.backgroundColor = tokens.surface.cgColor()
        hairline.frame = local
        hairline.borderColor = tokens.hairline.cgColor()
        highlight.frame = local
        let r = Metrics.cardRadius - RailMetrics.hairline
        let edge = RailMetrics.hairline / 2
        let path = CGMutablePath()
        let left = CGPoint(x: edge + r, y: r + edge), right = CGPoint(x: size.width - edge - r, y: r + edge)
        path.addArc(center: left, radius: r, startAngle: .pi * 1.25, endAngle: .pi * 1.5, clockwise: false)
        path.addLine(to: CGPoint(x: right.x, y: edge))
        path.addArc(center: right, radius: r, startAngle: .pi * 1.5, endAngle: .pi * 1.75, clockwise: false)
        highlight.path = path
        highlight.strokeColor = Depth.highlight.cgColor(alpha: Depth.highlightAlpha(appearance))
    }
}

/// Draws a view offscreen at a size and a scale for a still. The view needs no window of its own.
@MainActor
public enum RailStill {
    public static func image(
        of view: NSView, size: CGSize, scale: CGFloat, appearance: Design.Appearance, margin: CGFloat = 0
    ) -> CGImage? {
        _ = NSApplication.shared
        let total = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
        let holder = StillHolder(frame: CGRect(origin: .zero, size: total))
        holder.fieldColor = appearance.colors.bg.cgColor()
        let window = NSWindow(contentRect: holder.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance == .graphite ? .darkAqua : .aqua)
        window.contentView = holder
        view.frame = CGRect(x: margin, y: margin, width: size.width, height: size.height)
        holder.addSubview(view)
        holder.layoutSubtreeIfNeeded()
        view.layoutSubtreeIfNeeded()
        let image = StillCapture.image(of: holder, scale: scale)
        view.removeFromSuperview()
        return image
    }

    public static func png(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try data.write(to: url)
    }
}

private final class StillHolder: NSView {
    var fieldColor: CGColor = .black {
        didSet { layer?.backgroundColor = fieldColor }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func makeBackingLayer() -> CALayer { QuietLayer() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = fieldColor }
}
