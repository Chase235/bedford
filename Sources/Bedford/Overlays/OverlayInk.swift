import AppKit
import Design
import Observation

/// The palette a surface draws in, and the one place a token becomes a colour.
struct OverlayInk: Equatable, Sendable {
    var appearance: Design.Appearance

    init(_ appearance: Design.Appearance = .graphite) { self.appearance = appearance }

    var tokens: ColorTokens { appearance.colors }

    func cg(_ token: ColorToken, alpha: CGFloat = 1) -> CGColor { tokens[token].cgColor(alpha: alpha) }
    func ns(_ token: ColorToken) -> NSColor { NSColor(cgColor: cg(token)) ?? .clear }

    /// The fill under a selected segment or palette row, as pli's palette sets it. Everything on it takes `text`.
    var selection: ColorToken { appearance == .graphite ? .hairlineActive : .hairline }
}

/// Which palette the player pinned, and how a pin and the system's appearance become one of the two.
enum AppearancePin: String, CaseIterable, Sendable, Hashable {
    case system, graphite, day

    var title: String {
        switch self {
        case .system: "Follow the system"
        case .graphite: "Graphite"
        case .day: "Day"
        }
    }

    @MainActor
    func resolved(system: NSAppearance? = nil) -> Design.Appearance {
        switch self {
        case .graphite: return .graphite
        case .day: return .day
        case .system:
            let match = (system ?? NSApp?.effectiveAppearance)?.bestMatch(from: [.darkAqua, .aqua])
            return match == .aqua ? .day : .graphite
        }
    }
}

enum OverlayFonts {
    static func font(_ role: OverlayRole) -> NSFont {
        switch role.face {
        case .sfPro: return NSFont.systemFont(ofSize: role.size)
        case .sfMono: return NSFont.monospacedSystemFont(ofSize: role.size, weight: .regular)
        case .newYork:
            let base = NSFont.systemFont(ofSize: role.size)
            let serif = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
            return NSFont(descriptor: serif, size: role.size) ?? base
        }
    }

    /// One line's height in this role, whole points.
    static func lineHeight(_ role: OverlayRole) -> CGFloat {
        let font = font(role)
        return ceil(font.ascender - font.descender + font.leading)
    }
}

/// Sizes that Design does not carry. The palette's are pli's, which stand where the client shares a role. The rest are
/// named here so that no view holds a bare number.
enum OverlayMetrics {
    static let paletteMaxWidth: CGFloat = 500
    static let paletteTop: CGFloat = 0.05
    static let paletteHeader: CGFloat = 28
    static let paletteField: CGFloat = 48
    static let paletteRowPadding: CGFloat = 8
    static let paletteRowText: CGFloat = 16
    static let paletteRowGap: CGFloat = 4
    static let paletteListInset: CGFloat = 8
    static let paletteMaxRows = 8
    static let paletteInnerPadding: CGFloat = 16
    static let columnGap: CGFloat = 12
    static let rowRadius: CGFloat = 8
    static let hairline: CGFloat = 1
    static let focusStroke: CGFloat = 1.5
    static let focusInset: CGFloat = 2

    static let formWidth: CGFloat = 500
    static let controlHeight: CGFloat = 32
    static let labelGap: CGFloat = 6
    static let sectionGap: CGFloat = 16
}

nonisolated func withoutActions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

/// A flipped, layer-backed view: every surface here counts y down from its top.
class OverlayView: NSView {
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension OverlayInk {
    func attributes(
        _ role: OverlayRole, color: ColorToken? = nil, alignment: NSTextAlignment = .left,
        lineBreak: NSLineBreakMode = .byTruncatingTail
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = lineBreak
        paragraph.alignment = alignment
        var attributes: [NSAttributedString.Key: Any] = [
            .font: OverlayFonts.font(role), .foregroundColor: ns(color ?? role.color), .paragraphStyle: paragraph,
        ]
        if role.tracking != 0 { attributes[.kern] = role.size * role.tracking }
        return attributes
    }

    func width(of text: String, role: OverlayRole) -> CGFloat {
        (text as NSString).size(withAttributes: attributes(role)).width
    }

    /// One line, centred on the rectangle's middle and rounded down to a whole point.
    func drawLine(
        _ text: String, role: OverlayRole, in rect: CGRect, color: ColorToken? = nil, alignment: NSTextAlignment = .left,
        lineBreak: NSLineBreakMode = .byTruncatingTail
    ) {
        let height = OverlayFonts.lineHeight(role)
        let box = CGRect(
            x: rect.minX, y: rect.minY + ((rect.height - height) / 2).rounded(.down), width: rect.width, height: height)
        NSString(string: text).draw(
            with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: attributes(role, color: color, alignment: alignment, lineBreak: lineBreak))
    }

    /// Wrapped text from the rectangle's top.
    func drawWrapped(_ text: String, role: OverlayRole, in rect: CGRect, color: ColorToken? = nil) {
        NSString(string: text).draw(
            with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: attributes(role, color: color, lineBreak: .byWordWrapping))
    }

    func wrappedHeight(_ text: String, role: OverlayRole, width: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let box = NSString(string: text).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
            attributes: attributes(role, lineBreak: .byWordWrapping))
        return ceil(box.height)
    }

    func strokeFocusRing(around rect: CGRect, radius: CGFloat) {
        let ring = rect.insetBy(dx: -OverlayMetrics.focusInset, dy: -OverlayMetrics.focusInset)
        let reach = radius + OverlayMetrics.focusInset
        let path = NSBezierPath(roundedRect: ring, xRadius: reach, yRadius: reach)
        path.lineWidth = OverlayMetrics.focusStroke
        ns(.text).setStroke()
        path.stroke()
    }
}

/// A type role, as Design names it, with a colour of its own choosing. Design's own initializer is not public.
struct OverlayRole: Equatable, Sendable {
    var face: TypeFace
    var size: CGFloat
    var tracking: CGFloat
    var color: ColorToken

    init(face: TypeFace, size: CGFloat, tracking: CGFloat = 0, color: ColorToken) {
        self.face = face
        self.size = size
        self.tracking = tracking
        self.color = color
    }

    init(_ base: Design.TypeRole, color: ColorToken? = nil) {
        self.init(face: base.face, size: base.size, tracking: base.tracking, color: color ?? base.color)
    }
}

enum OverlayRoles {
    static let body = OverlayRole(TypeRoles.name)
    static let dim = OverlayRole(TypeRoles.name, color: .textDim)
    static let label = OverlayRole(TypeRoles.label)
    static let labelDim = OverlayRole(TypeRoles.label, color: .textDim)
    static let data = OverlayRole(TypeRoles.data)
    static let dataDim = OverlayRole(TypeRoles.dataRaised)
    static let dataText = OverlayRole(TypeRoles.data, color: .text)
    static let display = OverlayRole(TypeRoles.display)
    static let field = OverlayRole(face: .sfPro, size: TypeRoles.display.size, color: .text)
}

/// Re-reads a model's observable values and runs `onChange` after each change. One pass, re-armed by the change.
@MainActor
final class ModelWatch {
    private var stopped = false
    private let read: @MainActor () -> Void
    private let onChange: @MainActor () -> Void

    init(read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        self.read = read
        self.onChange = onChange
        arm()
    }

    func stop() { stopped = true }

    private func arm() {
        guard !stopped else { return }
        withObservationTracking {
            read()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                self.onChange()
                self.arm()
            }
        }
    }
}
