import AppKit
import Design
import Lichess
import Telemetry

/// What the main area shows when the player is signed out, the first launch included: Lichess first, with sign-in and
/// sign-up, then what works with no account.
final class SignedOutView: OverlayView {
    let model: AppModel
    var ink = OverlayInk() {
        didSet {
            guard ink != oldValue else { return }
            for button in buttons { button.ink = ink }
            needsDisplay = true
        }
    }

    private let signIn: OverlayButton
    private let create: OverlayButton
    /// Ends a sign-in that is waiting on Lichess. It takes Create's place while Lichess is open.
    private let cancel: OverlayButton
    private let computer: OverlayButton
    private let watch: OverlayButton
    private var buttons: [OverlayButton] { [signIn, create, cancel, computer, watch] }
    private var drawn: [DrawnText] = []
    private var rule: CGRect?
    private var follower: ModelWatch?
    private var wasSigningIn = false
    private var lastNotice: String?
    /// What was said aloud, so a test can read it.
    private(set) var announced: [String] = []

    static let columnWidth: CGFloat = 420

    static let title = "Play chess on the Lichess network"
    static let intro = "Lichess is an open-source chess server where people play more than five million games a day. Bedford plays your games there."
    static let permission = "Bedford asks Lichess for one permission, to play games on your account. Your sign-in stays in this Mac's Keychain."
    static let noAccount = "No account needed"
    static let foot = "Puzzles are open too, in the sidebar."
    static let waiting = "Finish in the Lichess window. A new account confirms its email first, then Lichess asks you to authorize Bedford."
    static let cancelled = "Sign in cancelled."

    init(model: AppModel) {
        self.model = model
        signIn = OverlayButton(title: "Sign in with Lichess", style: .solid)
        create = OverlayButton(title: "Create a free Lichess account", style: .outline)
        cancel = OverlayButton(title: "Cancel", style: .outline)
        computer = OverlayButton(title: "Play the computer", style: .outline)
        watch = OverlayButton(title: "Watch a classic game", style: .outline)
        super.init(frame: .zero)
        for button in buttons { addSubview(button) }
        signIn.onPress = { [weak self] in self?.start(.signIn, choice: "sign_in") }
        create.onPress = { [weak self] in self?.start(.createAccount, choice: "create_account") }
        cancel.onPress = { [weak self] in
            guard let model = self?.model else { return }
            Task { await model.cancelSignIn() }
        }
        computer.onPress = { [weak self] in
            guard let model = self?.model else { return }
            Telemetry.capture(.signedOutChoice(choice: "computer"))
            Task { await model.playComputer() }
        }
        watch.onPress = { [weak self] in
            Telemetry.capture(.signedOutChoice(choice: "watch"))
            self?.model.railView = .watch
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel("Signed out")
        follower = ModelWatch(read: { [model] in _ = (model.session, model.sessionKnown) }, onChange: { [weak self] in self?.refresh() })
        lastNotice = notice
        refresh()
    }

    isolated deinit { follower?.stop() }

    /// Times the home was counted as seen, so a test can read it.
    private(set) var viewedCount = 0
    private var counted = false

    /// Counted each time the home comes into view, once launch knows the player is signed out.
    override var isHidden: Bool {
        didSet {
            if isHidden { counted = false } else { countIfSeen() }
        }
    }

    private func countIfSeen() {
        guard !isHidden, !counted, model.sessionKnown, case .signedOut = model.session else { return }
        counted = true
        viewedCount += 1
        Telemetry.capture(.signinViewed)
    }

    private func start(_ start: SignInStart, choice: String) {
        Telemetry.capture(.signedOutChoice(choice: choice))
        Task { [model] in await model.signIn(start: start) }
    }

    /// What Tab visits, in the order drawn: the Lichess buttons, then the ones that need no account.
    var focusStops: [NSView] { buttons.filter { $0.isOn && !$0.isHidden } }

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
        countIfSeen()
        signIn.title = isSigningIn ? "Waiting for Lichess" : "Sign in with Lichess"
        signIn.isOn = !isSigningIn
        cancel.isHidden = !isSigningIn
        for button in [create, computer, watch] { button.isHidden = isSigningIn }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = min(Self.columnWidth, bounds.width - 2 * Metrics.padding)
        guard width > 0 else { return }
        let button = OverlayMetrics.controlHeight
        let gap = OverlayMetrics.columnGap
        let section = OverlayMetrics.sectionGap
        let label = OverlayMetrics.labelGap
        func height(_ text: String, _ role: OverlayRole) -> CGFloat { ink.wrappedHeight(text, role: role, width: width) }
        let top: [(String, OverlayRole, ColorToken?)] = (notice.map { [($0, OverlayRoles.body, .text)] } ?? [])
            + [(Self.intro, OverlayRoles.body, .text)]
        let under = isSigningIn ? Self.waiting : Self.permission
        let title = OverlayFonts.lineHeight(OverlayRoles.display)
        var total = title + section + top.reduce(0) { $0 + height($1.0, $1.1) + label } + section
            + button + gap + button + label + height(under, OverlayRoles.dim)
        if !isSigningIn {
            total += section + OverlayMetrics.hairline + section + height(Self.noAccount, OverlayRoles.labelDim) + label
                + button + label + height(Self.foot, OverlayRoles.dim)
        }
        var y = max(Metrics.padding, ((bounds.height - total) / 2).rounded(.down))
        let x = ((bounds.width - width) / 2).rounded()
        var items = [DrawnText(text: Self.title, role: OverlayRoles.display, rect: CGRect(x: x, y: y, width: width, height: title))]
        y += title + section
        func text(_ words: String, _ role: OverlayRole, _ color: ColorToken? = nil) {
            let h = height(words, role)
            items.append(DrawnText(text: words, role: role, rect: CGRect(x: x, y: y, width: width, height: h), color: color, wraps: true))
            y += h
        }
        for line in top {
            text(line.0, line.1, line.2)
            y += label
        }
        y += section - label
        signIn.frame = CGRect(x: x, y: y, width: width, height: button)
        y += button + gap
        create.frame = CGRect(x: x, y: y, width: width, height: button)
        cancel.frame = create.frame
        y += button + label
        text(under, OverlayRoles.dim)
        rule = nil
        if !isSigningIn {
            y += section
            rule = CGRect(x: x, y: y, width: width, height: OverlayMetrics.hairline)
            y += OverlayMetrics.hairline + section
            text(Self.noAccount, OverlayRoles.labelDim)
            y += label
            let half = ((width - gap) / 2).rounded(.down)
            computer.frame = CGRect(x: x, y: y, width: half, height: button)
            watch.frame = CGRect(x: x + half + gap, y: y, width: width - half - gap, height: button)
            y += button + label
            text(Self.foot, OverlayRoles.dim)
        }
        drawn = items
        setAccessibilityValue(spoken)
    }

    /// The home's words in the order they are drawn, after the title.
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
        if let rule, let context = NSGraphicsContext.current?.cgContext {
            context.setFillColor(ink.cg(.hairline))
            context.fill(rule)
        }
        for item in drawn {
            if item.wraps {
                ink.drawWrapped(item.text, role: item.role, in: item.rect, color: item.color)
            } else {
                ink.drawLine(item.text, role: item.role, in: item.rect, color: item.color)
            }
        }
    }
}
