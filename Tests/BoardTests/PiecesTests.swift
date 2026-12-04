import Board
import CoreGraphics
import Design
import Foundation
import Rules
import Testing

/// RGBA bytes of a sprite image, premultiplied, row 0 at the top.
private struct Pixels {
    let w: Int
    let h: Int
    let bytes: [UInt8]

    init(_ image: CGImage) {
        w = image.width
        h = image.height
        let data = image.dataProvider!.data!
        bytes = Array(UnsafeBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data)))
        precondition(image.bytesPerRow == w * 4)
    }

    func alpha(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * w + x) * 4 + 3]) }

    func rgb(_ x: Int, _ y: Int) -> SRGB {
        let i = (y * w + x) * 4
        let a = Double(bytes[i + 3]) / 255
        func un(_ v: UInt8) -> UInt8 { a == 0 ? 0 : UInt8(min(255, (Double(v) / a).rounded())) }
        return SRGB(red: un(bytes[i]), green: un(bytes[i + 1]), blue: un(bytes[i + 2]))
    }

    /// First and one past the last row holding a pixel at least half covered.
    var solidRows: (top: Int, bottom: Int)? {
        let rows = (0..<h).filter { y in (0..<w).contains { alpha($0, y) >= 128 } }
        guard let first = rows.first, let last = rows.last else { return nil }
        return (first, last + 1)
    }
}

private func luminance(_ c: SRGB) -> Double {
    func lin(_ v: UInt8) -> Double {
        let s = Double(v) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
}

private func contrast(_ a: SRGB, _ b: SRGB) -> Double {
    let (hi, lo) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
    return (hi + 0.05) / (lo + 0.05)
}

private let kinds = PieceKind.allCases
private let sides = PieceSide.allCases
private let colors = ColorTokens.graphite

private func height(of kind: PieceKind) -> Double {
    switch kind {
    case .king: Metrics.Pieces.kingHeight
    case .queen: Metrics.Pieces.queenHeight
    case .bishop: Metrics.Pieces.bishopHeight
    case .knight: Metrics.Pieces.knightHeight
    case .rook: Metrics.Pieces.rookHeight
    case .pawn: Metrics.Pieces.pawnHeight
    }
}

@Suite("Pieces")
struct PiecesTests {
    @Test("Every sprite is one square by one square with its foot at the centre", arguments: [14.0, 16, 21, 28, 44, 89, 104], [1.0, 2.0])
    func spriteFrame(square: Double, scale: Double) {
        let set = PieceLab.render(SpriteRequest(square: square, scale: scale))
        let n = Int((square * scale).rounded())
        for kind in kinds {
            for side in sides {
                let s = set.piece(kind, side)
                #expect(s.size == CGSize(width: square, height: square))
                #expect(s.image.width == n && s.image.height == n)
                #expect(s.foot == CGPoint(x: square / 2, y: square / 2))
            }
        }
    }

    @Test("Nothing in the Classic set touches the sprite's edge", arguments: [14.0, 21, 44, 89, 104], [1.0, 2.0])
    func clearOfTheEdge(square: Double, scale: Double) {
        let set = PieceLab.render(SpriteRequest(square: square, scale: scale, pieceSet: .classic))
        for kind in kinds {
            for side in sides {
                let p = Pixels(set.piece(kind, side).image)
                let edge = (0..<p.w).flatMap { [p.alpha($0, 0), p.alpha($0, p.h - 1), p.alpha(0, $0), p.alpha(p.w - 1, $0)] }
                #expect(edge.allSatisfy { $0 == 0 }, "\(kind) \(side) at \(square)")
            }
        }
    }

    @Test("The Bedford set switches to its small cut, with the bigger diamond, below 64 point squares")
    func bedfordCuts() {
        // 63.9 and 64 points at 4x both render 256 pixels, so only the cut differs. The diamond fills the king's
        // first tenth of the sprite's height in both cuts.
        func diamond(_ square: Double) -> Int {
            let p = Pixels(PieceLab.render(SpriteRequest(square: square, scale: 4, pieceSet: .bedford)).piece(.king, .light).image)
            let rows = (0..<p.h).map { y in (0..<p.w).filter { p.alpha($0, y) >= 128 }.count }
            guard let top = rows.firstIndex(where: { $0 > 0 }) else { return 0 }
            return rows[top..<min(p.h, top + p.h / 10)].max() ?? 0
        }
        #expect(diamond(63.9) > diamond(64))
    }

    @Test("Nothing in the Bedford set touches the sprite's edge from 21 points up", arguments: [21.0, 44, 89, 104], [1.0, 2.0])
    func bedfordClearOfTheEdge(square: Double, scale: Double) {
        let set = PieceLab.render(SpriteRequest(square: square, scale: scale, pieceSet: .bedford))
        for kind in kinds {
            for side in sides {
                let p = Pixels(set.piece(kind, side).image)
                let edge = (0..<p.w).flatMap { [p.alpha($0, 0), p.alpha($0, p.h - 1), p.alpha(0, $0), p.alpha(p.w - 1, $0)] }
                #expect(edge.allSatisfy { $0 == 0 }, "\(kind) \(side) at \(square)")
            }
        }
    }

    @Test("Each Classic piece stands its spec height within one hundredth on a base 12 hundredths up", arguments: [44.0, 89, 104], [1.0, 2.0])
    func heights(square: Double, scale: Double) {
        let set = PieceLab.render(SpriteRequest(square: square, scale: scale, pieceSet: .classic))
        let n = Double(Int((square * scale).rounded()))
        for kind in kinds {
            for side in sides {
                let rows = Pixels(set.piece(kind, side).image).solidRows!
                let stood = Double(rows.bottom - rows.top) / n
                let base = 1 - Double(rows.bottom) / n
                #expect(abs(stood - height(of: kind)) <= max(0.01, 1 / n), "\(kind) \(side) stands \(stood) at \(square)@\(scale)")
                #expect(abs(base - Metrics.Pieces.baseline) <= max(0.01, 1 / n), "\(kind) \(side) base \(base) at \(square)@\(scale)")
            }
        }
    }

    @Test("In every theme each side's fill holds 3 to 1 on both squares", arguments: [14.0, 44, 89])
    func fillContrast(square: Double) {
        for theme in BoardTheme.allCases {
            let set = PieceLab.render(SpriteRequest(square: square, scale: 2, theme: theme))
            let c = theme.colors
            for side in sides {
                // The pawn's head is plain fill at every size.
                let p = Pixels(set.piece(.pawn, side).image)
                let fill = p.rgb(p.w / 2, Int(Double(p.h) * 0.465))
                for ground in [c.squareLight, c.squareDark] {
                    #expect(contrast(fill, ground) >= 3, "\(theme) \(side) fill \(fill) on \(ground) is \(contrast(fill, ground))")
                }
            }
        }
    }

    @Test("The knight's mane holds 4.5 to 1 against its dark fill in every theme at 44 points")
    func darkMarks() {
        for theme in BoardTheme.allCases {
            #expect(contrast(theme.colors.markOnDark, theme.colors.pieceDark) >= 4.5, "\(theme)")
            #expect(contrast(theme.colors.markOnLight, theme.colors.pieceLight) >= 4.5, "\(theme)")
        }
    }

    @Test("Below the contour floor a Classic piece is its fill and its ring, with no mane")
    func smallSpritesAreSilhouettes() {
        for theme in BoardTheme.allCases {
            let set = PieceLab.render(SpriteRequest(square: 21, scale: 2, theme: theme, pieceSet: .classic))
            let c = theme.colors
            for kind in kinds {
                for (side, fill) in [(PieceSide.light, c.pieceLight), (.dark, c.pieceDark)] {
                    let p = Pixels(set.piece(kind, side).image)
                    for y in 0..<p.h {
                        for x in 0..<p.w where p.alpha(x, y) == 255 {
                            #expect(p.rgb(x, y) == fill || p.rgb(x, y) == c.ring, "\(theme) \(kind) \(side) has a mark at \(x),\(y)")
                        }
                    }
                }
            }
        }
    }

    @Test("The whole set at 89 points and scale 2 draws in well under a second", .enabled(if: releaseBuild))
    func drawTime() {
        let request = SpriteRequest(square: 89, scale: 2)
        _ = PieceLab.render(request)
        var best = Duration.seconds(10)
        for _ in 0..<5 {
            let clock = ContinuousClock()
            let took = clock.measure { _ = PieceLab.render(request) }
            best = min(best, took)
        }
        let ms = Double(best.components.attoseconds) / 1e15 + Double(best.components.seconds) * 1000
                #expect(ms < 400)
    }

    @Test("Both shadows stand their foot on the piece's foot", arguments: [44.0, 89], [1.0, 2.0])
    func shadowFeet(square: Double, scale: Double) {
        let set = PieceLab.render(SpriteRequest(square: square, scale: scale))
        for kind in kinds {
            let piece = set.piece(kind, .light)
            let p = Pixels(piece.image)
            let pieceCentre = centre(p)
            for shadow in [set.contactShadow(kind), set.castShadow(kind)] {
                let s = Pixels(shadow.image)
                // Offsets from each sprite's own foot, in pixels.
                let footX = shadow.foot.x * scale - piece.foot.x * scale
                let footY = shadow.foot.y * scale - piece.foot.y * scale
                #expect(abs(footX - footY) < 0.01 && footX >= 0)
                let c = centre(s)
                #expect(abs((c.x - footX) - pieceCentre.x) <= 1, "\(kind) shadow centre x")
                #expect(abs((c.y - footY) - pieceCentre.y) <= 1, "\(kind) shadow centre y")
                #expect(abs(shadow.size.width - (square + 2 * footX / scale)) < 0.01)
            }
        }
    }

    private func centre(_ p: Pixels) -> (x: Double, y: Double) {
        var sx = 0.0, sy = 0.0, weight = 0.0
        for y in 0..<p.h {
            for x in 0..<p.w {
                let a = Double(p.alpha(x, y))
                sx += a * (Double(x) + 0.5)
                sy += a * (Double(y) + 0.5)
                weight += a
            }
        }
        return (sx / weight, sy / weight)
    }
}
