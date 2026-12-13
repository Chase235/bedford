import AppKit
import Design
import QuartzCore

/// The one line under the board, in plain words, with the actions the game offers beside it. It is a live region: a
/// change is announced to VoiceOver as it lands.
@MainActor
public final class StatusLineView: NSView {
    public struct Content: Equatable {
        public var text: String
        /// A result takes New York 20, as the end of a game does in spec/04.
        public var isResult: Bool
        public var actions: [Action]

        public init(text: String, isResult: Bool = false, actions: [Action] = []) {
            self.text = text
            self.isResult = isResult
            self.actions = actions
        }
    }

    public struct Action: Equatable {
        public var id: String
        public var title: String
        public var isEnabled: Bool
        public var hold: TimeInterval?
        /// Drawn filled, for the one action the line exists to offer: Send for a placed move.
        public var isPrimary: Bool

        public init(id: String, title: String, isEnabled: Bool = true, hold: TimeInterval? = nil, isPrimary: Bool = false) {
            self.id = id
            self.title = title
            self.isEnabled = isEnabled
            self.hold = hold
            self.isPrimary = isPrimary
        }
    }

    public private(set) var content = Content(text: "")
    public private(set) var buttons: [StageButton] = []
    public private(set) var announcements: [String] = []
    public var appearanceTokens: Design.Appearance = .graphite { didSet { if appearanceTokens != oldValue { redraw() } } }
    public var scale: CGFloat = 2 { didSet { if scale != oldValue { redraw() } } }
    public var onAction: (@MainActor (String) -> Void)?
    /// True when the line shares a row with the player's name, so a result needs no lift to clear a second row.
    public var isInline = false { didSet { if isInline != oldValue { relayout() } } }
    public var makeGesture: (@MainActor (TimeInterval) -> HoldGesture)?

    private let textLayer = QuietTextLayer()
    private var hasText = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(textLayer)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    public func apply(_ next: Content, arrival: Bool = false) {
        let textChanged = next.text != content.text
        let actionsChanged = next.actions != content.actions
        content = next
        if actionsChanged { rebuildButtons() }
        redraw()
        if textChanged {
            announce(next.text)
            if arrival { arrive() }
        }
    }

    /// A line too long for its room shows its first sentence whole, not a word cut in half. A full stop after a
    /// digit is a move number or a square, so it ends nothing.
    static func fitted(_ text: String, room: CGFloat, measure: (String) -> CGFloat) -> String {
        guard measure(text) > room else { return text }
        var index = text.startIndex
        while let stop = text[index...].firstIndex(where: { $0 == "." || $0 == "?" }) {
            let next = text.index(after: stop)
            guard next < text.endIndex else { break }
            if text[next] == " ", stop > text.startIndex, text[text.index(before: stop)].isLetter {
                return String(text[..<next])
            }
            index = next
        }
        return text
    }

    /// The width the buttons need, with the gap before them.
    public var buttonsWidth: CGFloat {
        guard !buttons.isEmpty else { return 0 }
        return StageMetrics.textGap + buttons.map { StageButton.width(of: $0.title) }.reduce(0, +)
            + StageMetrics.buttonGap * CGFloat(buttons.count) + 2
    }

    /// The width the buttons and the first sentence on three lines need, which is what the line asks for when the row is
    /// short.
    public var leastWidth: CGFloat {
        let role = content.isResult ? TypeRoles.display : TypeRoles.name
        let first = Self.fitted(content.text, room: 0) { ceil(Faces.width($0, role)) }
        guard !content.isResult else { return ceil(Faces.width(first, role)) + buttonsWidth }
        var width = (ceil(Faces.width(first, role)) / CGFloat(Self.mostLines)).rounded(.down)
        let full = ceil(Faces.width(first, role))
        while width < full, Self.lineCount(first, in: width, role: role) > Self.mostLines { width += 4 }
        return min(width, full) + buttonsWidth
    }

    /// The strip is three lines of this type high.
    static let mostLines = 3

    static func lineCount(_ text: String, in width: CGFloat, role: TypeRole) -> Int {
        guard width > 0 else { return Int.max }
        let box = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
            attributes: [.font: Faces.font(role)])
        return Int((box.height / Faces.lineHeight(role)).rounded(.up))
    }

    /// What the line shows in its room: all of it on one line, all of it on up to three, its first sentence on one or up to three, and
    /// last the first sentence cut short.
    static func shown(_ text: String, room: CGFloat, role: TypeRole) -> (text: String, lines: Int) {
        let first = fitted(text, room: 0) { ceil(Faces.width($0, role)) }
        for candidate in [text, first] {
            if ceil(Faces.width(candidate, role)) <= room { return (candidate, 1) }
            let lines = lineCount(candidate, in: room, role: role)
            if lines <= mostLines { return (candidate, lines) }
        }
        return (first, 1)
    }

    /// The width the words and their buttons need on one line.
    public var requiredWidth: CGFloat {
        let role = content.isResult ? TypeRoles.display : TypeRoles.name
        return ceil(Faces.width(content.text, role)) + buttonsWidth
    }

    /// Buttons are kept by action id, so a held Resign or a focused button survives a change elsewhere on the line.
    private func rebuildButtons() {
        var kept: [String: StageButton] = [:]
        for button in buttons {
            let id = button.accessibilityIdentifier()
            let action = content.actions.first { $0.id == id }
            if let action, kept[id] == nil, (button.hold?.duration) == action.hold {
                kept[id] = button
            } else {
                button.removeFromSuperview()
            }
        }
        buttons = content.actions.map { action in
            let button = kept.removeValue(forKey: action.id) ?? makeButton(action)
            button.title = action.title
            button.isEnabled = action.isEnabled
            button.isPrimary = action.isPrimary
            return button
        }
        for leftover in kept.values { leftover.removeFromSuperview() }
    }

    private func makeButton(_ action: Action) -> StageButton {
        let gesture = action.hold.flatMap { makeGesture?($0) }
        let button = StageButton(title: action.title, hold: action.hold, gesture: gesture)
        button.setAccessibilityIdentifier(action.id)
        let id = action.id
        button.onPress = { [weak self] in self?.onAction?(id) }
        addSubview(button)
        return button
    }

    private func redraw() {
        for button in buttons {
            button.appearanceTokens = appearanceTokens
            button.scale = scale
        }
        relayout()
    }

    private func relayout() {
        let colors = appearanceTokens.colors
        let size = bounds.size
        var right = size.width
        let top = ((size.height - StageMetrics.buttonHitHeight) / 2).rounded(.down)
        for button in buttons.reversed() {
            let width = StageButton.width(of: button.title)
            button.frame = CGRect(x: right - width, y: top, width: width, height: StageMetrics.buttonHitHeight)
            right -= width + StageMetrics.buttonGap
        }
        let role = content.isResult ? TypeRoles.display : TypeRoles.name
        let line = Faces.lineHeight(role)
        let room = max(0, (buttons.isEmpty ? size.width : right) - StageMetrics.textGap)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let lift: CGFloat = content.isResult && !isInline ? Metrics.inset / 2 : 0
        let shown = content.isResult
            ? (text: Self.fitted(content.text, room: room) { ceil(Faces.width($0, role)) }, lines: 1)
            : Self.shown(content.text, room: room, role: role)
        let height = line * CGFloat(shown.lines)
        textLayer.frame = CGRect(x: 0, y: ((size.height - height) / 2).rounded(.down) - lift, width: room, height: height)
        Ink.set(textLayer, shown.text, role: role, colors: colors, scale: scale)
        textLayer.isWrapped = shown.lines > 1
        textLayer.truncationMode = .end
        CATransaction.commit()
        setAccessibilityValue(content.text)
    }

    /// The words of a result come in on the mark transition, once.
    private func arrive() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = Motion.markDuration
        let c = Motion.markCurve
        fade.timingFunction = CAMediaTimingFunction(controlPoints: c.x1, c.y1, c.x2, c.y2)
        textLayer.add(fade, forKey: "arrive")
    }

    private func announce(_ words: String) {
        defer { hasText = true }
        guard hasText, !words.isEmpty else { return }
        announcements.append(words)
        guard window != nil else { return }
        NSAccessibility.post(element: self, notification: .valueChanged)
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.low.rawValue])
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    public override func accessibilityLabel() -> String? { "Status" }
    public override func accessibilityValue() -> Any? { content.text }
    public override func accessibilityChildren() -> [Any]? { buttons }
}
