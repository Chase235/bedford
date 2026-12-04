import AppKit
import Board
import Design
import QuartzCore
import Rules

/// The matte round the board: the theme's border, half a square wide with rounded corners, carrying the files under
/// the board, the ranks down its left side and the wordmark centered on its right side, running along it. The letters
/// turn with the board.
@MainActor
public final class CoordinatesView: NSView {
    public private(set) var files: [String] = []
    public private(set) var ranks: [String] = []
    public var appearanceTokens: Design.Appearance = .graphite { didSet { if appearanceTokens != oldValue { draw() } } }
    public var scale: CGFloat = 2 { didSet { if scale != oldValue { draw() } } }
    public var orientation: Side = .white { didSet { if orientation != oldValue { draw() } } }
    public var square: Int = 0 { didSet { if square != oldValue { draw() } } }
    public var theme: BoardTheme = .green { didSet { if theme != oldValue { recolor(from: oldValue) } } }
    public var reduceMotion = false
    public var themeGlides = true
    /// Off for a preview too small to letter.
    public var showsLabels = true { didSet { if showsLabels != oldValue { draw() } } }

    private var fileLayers: [QuietTextLayer] = []
    private var rankLayers: [QuietTextLayer] = []
    private let matte = QuietLayer()
    private let checkWash = CAGradientLayer()
    private let wordmark = WordmarkLayer()
    private var washHeld = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        matte.cornerCurve = .continuous
        matte.shadowColor = CGColor(gray: 0, alpha: 1)
        matte.shadowOpacity = 0.45
        matte.shadowRadius = 4
        matte.shadowOffset = .zero
        layer?.addSublayer(matte)
        checkWash.cornerCurve = .continuous
        checkWash.opacity = 0
        checkWash.actions = ["opacity": NSNull(), "colors": NSNull(), "frame": NSNull(), "bounds": NSNull(), "position": NSNull(), "cornerRadius": NSNull()]
        layer?.addSublayer(checkWash)
        layer?.addSublayer(wordmark)
        for _ in 0..<8 {
            let file = QuietTextLayer(), rank = QuietTextLayer()
            layer?.addSublayer(file)
            layer?.addSublayer(rank)
            fileLayers.append(file)
            rankLayers.append(rank)
        }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        draw()
    }

    /// Graphite reads `textFaint` here and Day reads `textDim`, the two that clear 4.5 to 1 on the field (spec/03).
    public static func role(for appearance: Design.Appearance) -> TypeRole {
        appearance == .graphite ? TypeRoles.data : TypeRoles.dataRaised
    }

    private func draw() {
        let q = CGFloat(square)
        guard q > 0 else { return }
        let half = (q / 2).rounded(.down)
        let letters = Array("abcdefgh")
        files = (0..<8).map { String(letters[orientation == .white ? $0 : 7 - $0]) }
        ranks = (0..<8).map { String(orientation == .white ? 8 - $0 : $0 + 1) }
        let role = Self.role(for: appearanceTokens)
        let line = Faces.lineHeight(role)
        let colors = appearanceTokens.colors
        let ink = theme.colors.coordinates.cgColor()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        matte.frame = bounds
        matte.cornerRadius = q * Matte.radius
        matte.backgroundColor = theme.colors.matte.cgColor()
        matte.shadowPath = CGPath(roundedRect: bounds, cornerWidth: q * Matte.radius, cornerHeight: q * Matte.radius, transform: nil)
        checkWash.frame = bounds
        checkWash.cornerRadius = q * Matte.radius
        let mark = (q * Matte.logoHeight) / wordmark.bounds.height
        wordmark.fillColor = theme.colors.logo.cgColor()
        wordmark.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 2).scaledBy(x: mark, y: mark))
        wordmark.position = CGPoint(x: (half + 8 * q + bounds.width) / 2, y: bounds.height / 2)
        for index in 0..<8 {
            let x = half + CGFloat(index) * q
            let file = fileLayers[index]
            file.frame = CGRect(x: x, y: half + 8 * q + ((half - line) / 2).rounded(.down), width: q, height: line)
            Ink.set(file, files[index], role: role, colors: colors, scale: scale, alignment: .center, color: ink)
            let rank = rankLayers[index]
            rank.frame = CGRect(x: 0, y: half + CGFloat(index) * q + ((q - line) / 2).rounded(.down), width: half, height: line)
            Ink.set(rank, ranks[index], role: role, colors: colors, scale: scale, alignment: .center, color: ink)
        }
        wordmark.isHidden = !showsLabels
        for text in fileLayers + rankLayers { text.isHidden = !showsLabels }
        CATransaction.commit()
    }

    private func recolor(from old: BoardTheme) {
        draw()
        guard themeGlides, !reduceMotion, square > 0 else { return }
        let curve = CAMediaTimingFunction(controlPoints: Motion.markCurve.x1, Motion.markCurve.y1, Motion.markCurve.x2, Motion.markCurve.y2)
        for (target, key, from) in [
            (matte as CALayer, "backgroundColor", old.colors.matte.cgColor()), (wordmark as CALayer, "fillColor", old.colors.logo.cgColor()),
        ] {
            let fade = CABasicAnimation(keyPath: key)
            fade.fromValue = from
            fade.duration = Motion.markDuration * 2
            fade.timingFunction = curve
            target.add(fade, forKey: key)
        }
    }
}

extension CoordinatesView {
    static let washPeak: Float = 0.9
    static let washHold: Float = 0.35

    /// The matte style of check: one flash, red along the edge of the side in check and the theme's ring green along
    /// the other, blended between. A mate flashes once and keeps a faint wash until it is cleared.
    public func mark(_ mark: CheckMark) {
        switch mark {
        case .check(let top):
            paint(dangerAtTop: top)
            pulse(holds: false)
        case .mate(let top):
            paint(dangerAtTop: top)
            pulse(holds: true)
        case .hold(let top):
            paint(dangerAtTop: top)
            washHeld = true
            fade(to: Self.washHold)
        case .clear:
            washHeld = false
            fade(to: 0)
        }
    }

    private func paint(dangerAtTop: Bool) {
        let danger = CheckInk.danger.cgColor(), power = theme.colors.ring.cgColor()
        checkWash.colors = dangerAtTop ? [danger, power] : [power, danger]
        checkWash.startPoint = CGPoint(x: 0.5, y: 0)
        checkWash.endPoint = CGPoint(x: 0.5, y: 1)
    }

    private func pulse(holds: Bool) {
        washHeld = holds
        let end: Float = holds ? Self.washHold : 0
        checkWash.removeAnimation(forKey: "fade")
        checkWash.opacity = end
        let flash = CAKeyframeAnimation(keyPath: "opacity")
        if reduceMotion {
            flash.values = [0, Self.washPeak, Self.washPeak, end]
            flash.keyTimes = [0, 0.12, 0.88, 1]
            flash.duration = 1.0
        } else {
            flash.values = [0, Self.washPeak, end]
            flash.keyTimes = [0, 0.16, 1]
            flash.duration = 0.76
            flash.timingFunction = CAMediaTimingFunction(
                controlPoints: Motion.markCurve.x1, Motion.markCurve.y1, Motion.markCurve.x2, Motion.markCurve.y2)
        }
        checkWash.add(flash, forKey: "flash")
    }

    private func fade(to target: Float) {
        let from = checkWash.presentation()?.opacity ?? checkWash.opacity
        checkWash.removeAnimation(forKey: "flash")
        checkWash.opacity = target
        guard from != target, !reduceMotion, window != nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = target
        fade.duration = Motion.markDuration
        checkWash.add(fade, forKey: "fade")
    }
}
