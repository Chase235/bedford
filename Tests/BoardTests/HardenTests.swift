import AppKit
@testable import Board
import Design
import Rules
import Testing

private struct Alpha {
    let w: Int
    let h: Int
    let bytes: [UInt8]

    init(_ image: CGImage) {
        w = image.width
        h = image.height
        let data = image.dataProvider!.data!
        bytes = Array(UnsafeBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data)))
    }

    func a(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * w + x) * 4 + 3]) }
    func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
        let i = (y * w + x) * 4
        return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
    }
    var solid: Int { (0..<w * h).filter { Int(bytes[$0 * 4 + 3]) >= 128 }.count }
}

@MainActor
@Suite("The turned board")
struct TurnedBoardTests {
    @Test("A turned board keeps the layer position its view gave it")
    func layerStays() throws {
        let h = Harness()
        h.view.frame = CGRect(x: 120, y: 56, width: 712, height: 712)
        let layer = try #require(h.view.layer)
        let before = (layer.position, layer.bounds, layer.anchorPoint)
        var model = h.model
        model.orientation = .black
        h.view.setModel(model, animated: false)
        #expect(layer.position == before.0)
        #expect(layer.bounds == before.1)
        #expect(layer.anchorPoint == before.2)
        #expect(layer.frame.origin == CGPoint(x: 120, y: 56))
        model.orientation = .white
        h.view.setModel(model, animated: false)
        #expect(layer.frame.origin == CGPoint(x: 120, y: 56))
    }

    @Test("The stage draws only on sublayers of the view's layer")
    func stageDrawsBelow() {
        let h = Harness()
        let stage = h.view.stage
        #expect(stage.rootLayer.sublayers?.count == 1)
        #expect(stage.rootLayer.sublayers?.first === stage.content)
        #expect(stage.content.frame.origin == .zero)
    }
}

@MainActor
@Suite("The target frame")
struct TargetFrameTests {
    @Test("A resting board with focus shows no frame")
    func restingFocus() {
        let h = Harness()
        #expect(h.view.becomeFirstResponder())
        #expect(h.view.cursor != nil)
        #expect(h.view.markSpec().frames.isEmpty)
        h.view.refreshMarks()
        #expect(h.view.stage.marksLayer.sublayers?.isEmpty ?? true)
    }

    @Test("The first Option-arrow shows the frame and the pointer hides it")
    func steeringThenPointer() {
        let h = Harness()
        _ = h.view.becomeFirstResponder()
        h.view.steer(dx: 1, dy: 0)
        #expect(h.view.markSpec().frames == [h.view.cursor!])
        h.view.pointerDown(at: h.center("a5"), time: 0)
        #expect(h.view.markSpec().frames.isEmpty)
        h.view.pointerUp(at: h.center("a5"), time: 0)
        #expect(h.view.markSpec().frames.isEmpty)
    }

    @Test("Escape hides the frame and the next Escape reaches the app")
    func escapeHides() {
        let h = Harness()
        _ = h.view.becomeFirstResponder()
        h.view.steer(dx: 0, dy: 0)
        #expect(!h.view.markSpec().frames.isEmpty)
        #expect(h.view.escape())
        #expect(h.view.markSpec().frames.isEmpty)
        #expect(!h.view.escape())
        #expect(h.escapes == 1)
    }

    @Test("A resting Escape with focus reaches the app at once")
    func restingEscape() {
        let h = Harness()
        _ = h.view.becomeFirstResponder()
        #expect(!h.view.escape())
        #expect(h.escapes == 1)
    }

    @Test("A drag shows the frame over a legal square only")
    func dragFrame() {
        let h = Harness()
        _ = h.view.becomeFirstResponder()
        h.press("e2")
        h.view.pointerDragged(to: h.center("e4"), time: h.time)
        #expect(h.view.markSpec().frames == [Harness.sq("e4")])
        h.view.pointerDragged(to: h.center("a8"), time: h.time)
        #expect(h.view.markSpec().frames.isEmpty)
        h.view.pointerUp(at: h.center("a8"), time: h.time)
        #expect(h.view.markSpec().frames.isEmpty)
    }

    @Test("Steering keeps working after the pointer was used")
    func steerAgain() {
        let h = Harness()
        h.view.steer(dx: 0, dy: 0)
        h.view.pointerDown(at: h.center("a5"), time: 0)
        h.view.pointerUp(at: h.center("a5"), time: 0)
        h.view.steer(dx: 0, dy: 0)
        #expect(h.view.markSpec().frames.count == 1)
    }
}

@MainActor
@Suite("Arrows and tints")
struct ArrowTests {
    @Test("An arrow carries a one point keyline edge, in the keyline colour")
    func keyline() throws {
        let h = Harness()
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("f3"))
        let shape = try #require(h.view.stage.arrowsLayer.sublayers?.first as? CAShapeLayer)
        #expect(shape.lineWidth == Metrics.Marks.arrowKeyline)
        #expect(Metrics.Marks.arrowKeyline == 1)
        #expect(shape.strokeColor == ColorTokens.graphite.keyline.cgColor())
        #expect(try #require(shape.fillColor).alpha == BoardAlpha.arrow)
    }

    @Test("The keyline thickens by half a point under Increase Contrast")
    func keylineIncreased() throws {
        let h = Harness()
        h.view.increaseContrastOverride = true
        h.view.rightPointerDown(at: h.center("g1"))
        h.view.rightPointerUp(at: h.center("f3"))
        let shape = try #require(h.view.stage.arrowsLayer.sublayers?.first as? CAShapeLayer)
        #expect(shape.lineWidth == Metrics.Marks.arrowKeyline + Metrics.Marks.increasedContrastStroke)
    }

    @Test("Under Increase Contrast a marked square still changes, and every piece keeps 3 to 1 on it")
    func tintsIncreased() {
        for theme in BoardTheme.allCases {
            let p = BoardPalette(.graphite, theme: theme, increasedContrast: true)
            let plain = BoardPalette(.graphite, theme: theme)
            let origin = { (palette: BoardPalette) in palette.tints(for: Move(uci: "e2e4")!, kind: .sent)[0].color }
            #expect(origin(p) != origin(plain), "\(theme): the origin takes more of the mark")
            for kind in [TintKind.sent, .placed] {
                for tint in p.tints(for: Move(uci: "e2e4")!, kind: kind) {
                    let tone = p.tone(of: tint.square)
                    #expect(tint.color != tone, "\(theme) \(kind) over \(tone)")
                    if kind == .placed { #expect(BoardPalette.contrast(tint.color, tone) >= 1.15, "\(theme) placed over \(tone)") }
                    #expect(BoardPalette.contrast(p.pieceDark, tint.color) >= 3.0)
                    #expect(BoardPalette.contrast(p.pieceLight, tint.color) >= 3.0)
                }
            }
        }
    }
}

@Suite("Small silhouettes")
struct SilhouetteTests {
    private let ink = SRGB(hex: 0xA7A198)

    @Test("A silhouette is one flat colour with no marks, at every size from 12 to 24", arguments: [12.0, 16, 21, 24], [1.0, 2.0])
    func flat(points: Double, scale: Double) {
        for kind in PieceKind.allCases {
            let image = PieceLab.silhouette(kind, color: ink, points: points, scale: scale)
            let n = Int((points * scale).rounded())
            #expect(image.width == n && image.height == n)
            let p = Alpha(image)
            var opaque = 0
            for y in 0..<p.h {
                for x in 0..<p.w {
                    let a = p.a(x, y)
                    let (r, g, b) = p.rgb(x, y)
                    if a == 255 {
                        opaque += 1
                        #expect(r == Int(ink.red) && g == Int(ink.green) && b == Int(ink.blue), "\(kind) has a mark at \(x),\(y)")
                    } else if a > 0 {
                        // Premultiplied edge pixels carry the same colour at their coverage.
                        #expect(abs(r - Int(ink.red) * a / 255) <= 2 && abs(b - Int(ink.blue) * a / 255) <= 2)
                    }
                }
            }
            #expect(opaque > 0, "\(kind) draws nothing")
        }
    }

    /// Round 5 drew the king and queen as crowns alone, so the bishop and knight stand tallest and the crowns sit
    /// between them and the rook.
    @Test("The set keeps its order of size: pawn smallest, bishop tallest, the crowns between, all on one baseline")
    func order() {
        func rows(_ kind: PieceKind) -> (top: Int, bottom: Int) {
            let p = Alpha(PieceLab.silhouette(kind, color: ink, points: 24, scale: 2))
            let ys = (0..<p.h).filter { y in (0..<p.w).contains { p.a($0, y) >= 128 } }
            return (ys.first!, ys.last! + 1)
        }
        #expect(rows(.pawn).top > rows(.rook).top)
        #expect(rows(.rook).top > rows(.queen).top)
        #expect(rows(.queen).top > rows(.king).top)
        #expect(rows(.king).top > rows(.knight).top)
        #expect(rows(.knight).top > rows(.bishop).top)
        let bottoms = Set(PieceKind.allCases.map { rows($0).bottom })
        #expect(bottoms.count == 1)
    }

    @Test("The Classic knight weighs between the bishop and a little over the rook")
    func mass() {
        func area(_ kind: PieceKind) -> Int { Alpha(PieceLab.silhouette(kind, color: ink, points: 24, scale: 4, pieceSet: .classic)).solid }
        #expect(area(.knight) > area(.bishop))
        #expect(Double(area(.knight)) <= 1.12 * Double(area(.rook)))
    }
}

@MainActor
@Suite("Legal marks can be turned off")
struct LegalMarksSwitchTests {
    @Test("A selected piece shows no legal squares when the switch is off, and the move still plays")
    func hidden() {
        let h = Harness()
        h.press("e2")
        h.view.pointerUp(at: h.center("e2"), time: h.time)
        #expect(h.view.markSpec().legalEmpty.count == 2)
        h.view.legalMarksShown = false
        #expect(h.view.markSpec().legalEmpty.isEmpty && h.view.markSpec().legalCapture.isEmpty)
        h.press("e4")
        h.run(2)
        #expect(h.made == [Move(uci: "e2e4")!])
    }
}
