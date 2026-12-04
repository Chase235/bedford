import AppKit
import Design

/// What the main area shows when the player is signed out: the Sign in action, what Bedford asks Lichess for, where the
/// token lives, and the two things that need no account.
final class SignedOutView: OverlayView {
    let model: AppModel
    var ink = OverlayInk() {
        didSet {
            guard ink != oldValue else { return }
            for button in [signIn, watch, local] { button.ink = ink }
            needsDisplay = true
        }
    }

    private let signIn: OverlayButton
    private let watch: OverlayButton
    private let local: OverlayButton
    private var drawn: [DrawnText] = []
    private var follower: ModelWatch?
    private var wasSigningIn = false
    private var lastNotice: String?
    /// What was said aloud, so a test can read it.
    private(set) var announced: [String] = []

    static let columnWidth: CGFloat = 420

    static let intro = "Bedford plays on Lichess, a free chess site. If you have no account, make one at lichess.org first."
    static let paletteLine = RailMessage.paletteHint
    static let cancelled = "Sign in cancelled."
    static let permission = "Bedford asks Lichess for one permission: to play games on your account."
    static let keychain = "Your sign-in token stays in the Keychain on this Mac and goes nowhere else."
    static let skip = "You can skip this. Watch and play on this Mac work with no account."

    init(model: AppModel) {
        self.model = model
        signIn = OverlayButton(title: "Sign in with Lichess", style: .solid)
        watch = OverlayButton(title: "Watch a game", style: .outline)
        local = OverlayButton(title: "Play on this Mac", style: .outline)
        super.init(frame: .zero)
        for button in [signIn, watch, local] { addSubview(button) }
        signIn.onPress = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.run(.signIn) }
        }
        watch.onPress = { [weak self] in self?.model.railView = .watch }
        local.onPress = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.openLocalGame() }
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Signed out")
        follower = ModelWatch(read: { [model] in _ = model.session }, onChange: { [weak self] in self?.refresh() })
        lastNotice = notice
        refresh()
    }

    isolated deinit { follower?.stop() }

    /// What Tab visits: Sign in first, then Watch a game and Play on this Mac.
    var focusStops: [NSView] { [signIn, watch, local].filter { $0.isOn } }

    var isSigningIn: Bool { model.session == .signingIn }

    var notice: String? {
        if case .signedOut(let words) = model.session { return words }
        return nil
    }

    /// Places the view in a rectangle of its parent. The window's join step calls this with the board's area.
    func layOut(in rect: CGRect) {
        frame = rect
        layoutSubtreeIfNeeded()
        needsLayout = true
    }

    func refresh() {
        announceChanges()
        signIn.title = isSigningIn ? "Waiting for Lichess" : "Sign in with Lichess"
        signIn.isOn = !isSigningIn
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = min(Self.columnWidth, bounds.width - 2 * Metrics.padding)
        guard width > 0 else { return }
        var lines: [(String, OverlayRole, ColorToken?)] = []
        if let notice { lines.append((notice, OverlayRoles.body, .text)) }
        lines.append((Self.intro, OverlayRoles.body, .text))
        lines.append((Self.permission, OverlayRoles.body, .text))
        lines.append((Self.keychain, OverlayRoles.dim, nil))
        lines.append((Self.skip, OverlayRoles.dim, nil))
        lines.append((Self.paletteLine, OverlayRoles.dim, nil))
        let title = OverlayFonts.lineHeight(OverlayRoles.display)
        let heights = lines.map { ink.wrappedHeight($0.0, role: $0.1, width: width) }
        let button = OverlayMetrics.controlHeight
        let total = title + OverlayMetrics.sectionGap + heights.reduce(0) { $0 + $1 + OverlayMetrics.labelGap }
            + OverlayMetrics.sectionGap + button + OverlayMetrics.columnGap + button
        var y = max(Metrics.padding, ((bounds.height - total) / 2).rounded(.down))
        let x = ((bounds.width - width) / 2).rounded()
        var items = [DrawnText(text: "Sign in to play", role: OverlayRoles.display, rect: CGRect(x: x, y: y, width: width, height: title))]
        y += title + OverlayMetrics.sectionGap
        for (index, line) in lines.enumerated() {
            items.append(DrawnText(text: line.0, role: line.1, rect: CGRect(x: x, y: y, width: width, height: heights[index]), color: line.2, wraps: true))
            y += heights[index] + OverlayMetrics.labelGap
        }
        y += OverlayMetrics.sectionGap
        signIn.frame = CGRect(x: x, y: y, width: width, height: button)
        y += button + OverlayMetrics.columnGap
        let half = ((width - OverlayMetrics.columnGap) / 2).rounded(.down)
        watch.frame = CGRect(x: x, y: y, width: half, height: button)
        local.frame = CGRect(x: x + half + OverlayMetrics.columnGap, y: y, width: half, height: button)
        drawn = items
        setAccessibilityValue(spoken)
    }

    /// The card's words in the order they are drawn, notice first.
    var spoken: String { drawn.dropFirst().map(\.text).joined(separator: " ") }

    private func announceChanges() {
        defer {
            wasSigningIn = isSigningIn
            lastNotice = notice
        }
        var words: String?
        if let notice, notice != lastNotice { words = notice }
        if wasSigningIn, !isSigningIn, notice == nil, case .signedOut = model.session { words = Self.cancelled }
        guard let words else { return }
        announced.append(words)
        guard window != nil else { return }
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    override func draw(_ dirtyRect: NSRect) {
        for item in drawn {
            if item.wraps {
                ink.drawWrapped(item.text, role: item.role, in: item.rect, color: item.color)
            } else {
                ink.drawLine(item.text, role: item.role, in: item.rect, color: item.color)
            }
        }
    }
}
