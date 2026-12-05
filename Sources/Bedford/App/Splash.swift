import AppKit
import Board
import Design
import QuartzCore

/// The launch card (state/2026-12-05-splash-design.md): the park painting set in the Slate board's matte, with the
/// wordmark and knight in the foot filling in the accent while the app reads the account, draws its window and loads
/// the library behind it. Lengths are points. The painting is 1680 x 720 px at two pixels a point.
enum Splash {
    static let image = CGSize(width: 840, height: 360)
    /// The board's unit, an eighth of the painting's height, so the matte keeps the board's proportions.
    private static var square: CGFloat { image.height / 8 }
    static var side: CGFloat { Matte.width * square }
    static var radius: CGFloat { Matte.radius * square }
    static let foot: CGFloat = 72
    static let markHeight: CGFloat = 22
    static var knightGap: CGFloat { markHeight / 4 }
    static var card: CGSize { CGSize(width: image.width + 2 * side, height: side + image.height + foot) }
    static let shadowMargin: CGFloat = 48
    static var window: CGSize { CGSize(width: card.width + 2 * shadowMargin, height: card.height + 2 * shadowMargin) }
    static let colors = BoardTheme.slate.colors
    /// Bedford's one accent, the last move's gold, which also sits in the painting's lit ochres.
    static let fill = ColorTokens.graphite.accent

    static let duration: TimeInterval = 3
    static let slowEnd: TimeInterval = 2
    static let slowShare: CGFloat = 0.3
    static let fadeIn: TimeInterval = 0.2
    static let fadeOut: TimeInterval = 0.18

    static func shows(trace: Bool, idle: Bool) -> Bool { !trace && !idle }

    /// Linear to `slowShare` over the first two seconds, then a curve that leaves at the same speed and ends full.
    static func progress(at t: TimeInterval) -> CGFloat {
        if t <= 0 { return 0 }
        if t >= duration { return 1 }
        if t <= slowEnd { return slowShare * CGFloat(t / slowEnd) }
        let x = CGFloat((t - slowEnd) / (duration - slowEnd))
        let rest = 1 - slowShare
        // a x + (1 - a) x^3, with a chosen so the speed at the turn matches the slow part's.
        let a = slowShare / CGFloat(slowEnd) * CGFloat(duration - slowEnd) / rest
        return slowShare + rest * (a * x + (1 - a) * x * x * x)
    }

    static func loadImage() -> CGImage? {
        guard let url = Bundle.module.url(forResource: "park", withExtension: "jpg", subdirectory: "Splash"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// The card's layers. Frames are in the card's coordinates, origin at its bottom left.
@MainActor
final class SplashScene {
    let root = CALayer()
    private let shadow = CALayer()
    private let card = CALayer()
    private let picture = CALayer()
    private let mark = CALayer()
    private let base = CAShapeLayer()
    private let reveal = CALayer()
    private let gold = CAShapeLayer()
    private(set) var wordFrame = CGRect.zero
    private(set) var knightFrame = CGRect.zero
    private(set) var markWidth: CGFloat = 0
    var footFrame: CGRect { CGRect(x: 0, y: 0, width: Splash.card.width, height: Splash.foot) }
    var fillWidth: CGFloat { reveal.bounds.width }

    init(image: CGImage?) {
        let cardRect = CGRect(origin: CGPoint(x: Splash.shadowMargin, y: Splash.shadowMargin), size: Splash.card)
        root.frame = CGRect(origin: .zero, size: Splash.window)
        shadow.frame = cardRect
        shadow.shadowPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: Splash.card), cornerWidth: Splash.radius, cornerHeight: Splash.radius,
            transform: nil)
        shadow.shadowColor = CGColor(gray: 0, alpha: 1)
        shadow.shadowOpacity = 0.45
        shadow.shadowRadius = 24
        shadow.shadowOffset = CGSize(width: 0, height: -10)
        card.frame = cardRect
        card.backgroundColor = Splash.colors.matte.cgColor()
        card.cornerRadius = Splash.radius
        card.cornerCurve = .continuous
        card.masksToBounds = true
        picture.frame = CGRect(x: Splash.side, y: Splash.foot, width: Splash.image.width, height: Splash.image.height)
        picture.contents = image
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        root.addSublayer(shadow)
        root.addSublayer(card)
        card.addSublayer(picture)
        buildMark()
        card.addSublayer(mark)
    }

    /// The wordmark and the knight as one path in the mark's own coordinates, y down, both `markHeight` tall.
    private func buildMark() {
        let height = Splash.markHeight
        let word = WordmarkLayer.outline()
        let wordBox = word.boundingBoxOfPath
        let wordScale = height / wordBox.height
        var wordMove = CGAffineTransform(scaleX: wordScale, y: wordScale).translatedBy(x: -wordBox.minX, y: -wordBox.minY)
        let knight = BedfordMark.knight
        let knightBox = knight.boundingBoxOfPath
        let knightScale = height / knightBox.height
        let wordWidth = wordBox.width * wordScale
        let knightX = wordWidth + Splash.knightGap
        var knightMove = CGAffineTransform(translationX: knightX, y: 0).scaledBy(x: knightScale, y: knightScale)
            .translatedBy(x: -knightBox.minX, y: -knightBox.minY)
        let path = CGMutablePath()
        if let moved = word.copy(using: &wordMove) { path.addPath(moved) }
        if let moved = knight.copy(using: &knightMove) { path.addPath(moved) }
        markWidth = knightX + knightBox.width * knightScale
        let origin = CGPoint(
            x: ((Splash.card.width - markWidth) / 2).rounded(), y: ((Splash.foot - height) / 2).rounded())
        mark.frame = CGRect(origin: origin, size: CGSize(width: markWidth, height: height))
        mark.isGeometryFlipped = true
        wordFrame = CGRect(x: origin.x, y: origin.y, width: wordWidth, height: height)
        knightFrame = CGRect(x: origin.x + knightX, y: origin.y, width: markWidth - knightX, height: height)
        base.frame = mark.bounds
        base.path = path
        base.fillColor = Splash.colors.logo.cgColor()
        reveal.anchorPoint = .zero
        reveal.frame = CGRect(x: 0, y: 0, width: 0, height: height)
        reveal.masksToBounds = true
        gold.frame = mark.bounds
        gold.path = path
        gold.fillColor = Splash.fill.cgColor()
        mark.addSublayer(base)
        mark.addSublayer(reveal)
        reveal.addSublayer(gold)
    }

    /// The fill at one moment, with no animation.
    func show(progress: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reveal.bounds.size.width = markWidth * min(1, max(0, progress))
        CATransaction.commit()
    }

    /// Plays the fill over the whole card, sampled from `Splash.progress` every twentieth of a second.
    func playFill(begin: CFTimeInterval) {
        show(progress: 1)
        let steps = Int(Splash.duration * 20)
        let fill = CAKeyframeAnimation(keyPath: "bounds.size.width")
        fill.values = (0...steps).map { NSNumber(value: Double(markWidth * Splash.progress(at: Splash.duration * Double($0) / Double(steps)))) }
        fill.duration = Splash.duration
        fill.beginTime = begin
        fill.fillMode = .backwards
        reveal.add(fill, forKey: "fill")
    }
}

/// The card's window: borderless and clear, so the card's own corners and shadow are all that show. A click or a key
/// skips it; Command keys still reach the menu.
@MainActor
final class SplashWindow: NSWindow {
    var onSkip: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if event.modifierFlags.contains(.command) { super.sendEvent(event) }
            onSkip?()
        default:
            super.sendEvent(event)
        }
    }
}

/// Shows the card for `Splash.duration`, then hands over to the main window and fades. A skip hands over at once.
@MainActor
final class SplashController {
    typealias Schedule = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void

    /// Runs once, when the main window should show.
    var onHandoff: (@MainActor () -> Void)?
    private(set) var scene: SplashScene?
    private var window: SplashWindow?
    private let reducesMotion: Bool
    private let schedule: Schedule
    private var handedOver = false

    init(image: CGImage?, reducesMotion: Bool, schedule: @escaping Schedule = SplashController.afterDelay) {
        self.reducesMotion = reducesMotion
        self.schedule = schedule
        scene = SplashScene(image: image)
    }

    static func afterDelay(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }

    var isShowing: Bool { window != nil && !handedOver }

    func start(present: (NSWindow) -> Void = { $0.makeKeyAndOrderFront(nil) }) {
        guard let scene, window == nil else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(origin: .zero, size: Splash.window)
        let frame = CGRect(
            x: (visible.midX - Splash.window.width / 2).rounded(), y: (visible.midY - Splash.window.height / 2).rounded(),
            width: Splash.window.width, height: Splash.window.height)
        let window = SplashWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovable = false
        window.setAccessibilityLabel("Bedford")
        let content = NSView(frame: CGRect(origin: .zero, size: Splash.window))
        content.layer = scene.root
        content.wantsLayer = true
        window.contentView = content
        window.onSkip = { [weak self] in self?.skip() }
        self.window = window
        let begin = CACurrentMediaTime()
        scene.playFill(begin: begin)
        if !reducesMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Splash.fadeIn
            scene.root.add(fade, forKey: "in")
        }
        present(window)
        schedule(Splash.duration) { [weak self] in self?.finish() }
    }

    func skip() { finish() }

    private func finish() {
        guard !handedOver else { return }
        handedOver = true
        onHandoff?()
        let out = reducesMotion ? Motion.reducedDissolve : Splash.fadeOut
        NSAnimationContext.runAnimationGroup { context in
            context.duration = out
            window?.animator().alphaValue = 0
        }
        schedule(out) { [weak self] in
            self?.window?.orderOut(nil)
            self?.window = nil
            self?.scene = nil
        }
    }
}
