import Board
import CoreGraphics
import Design
import Foundation
import Rules

/// A small board drawn once per position into a bitmap and kept, in its own theme. Eight squares of the two tones, the last move tinted
/// over its own tone, and the pieces as the Board module's sprites. Nothing here draws at rest: a tile asks for its
/// bitmap when its position, size or palette changes and gets the kept one otherwise.
@MainActor
enum MiniBoard {
    struct Key: Hashable {
        var position: Position?
        var lastMove: Move?
        var side: Side
        var square: Int
        var scale: Int
        var appearance: Design.Appearance
        var increasedContrast: Bool
        var theme: BoardTheme
        var pieceSet: PieceSet
    }

    private struct SpriteKey: Hashable {
        var square: Int
        var scale: Int
        var increasedContrast: Bool
        var theme: BoardTheme
        var pieceSet: PieceSet
    }

    private static var images: [Key: CGImage] = [:]
    private static var sprites: [SpriteKey: SpriteSet] = [:]
    /// How many bitmaps were drawn, so a test can see that a repeat is kept.
    private(set) static var drawn = 0
    private static let limit = 512

    static func image(
        position: Position?, lastMove: Move?, side: Side, square: Int, scale: Int, appearance: Design.Appearance,
        increasedContrast: Bool, theme: BoardTheme = .green, pieceSet: PieceSet = .bedford
    ) -> CGImage? {
        let key = Key(
            position: position, lastMove: lastMove, side: side, square: square, scale: scale, appearance: appearance,
            increasedContrast: increasedContrast, theme: theme, pieceSet: pieceSet)
        if let kept = images[key] { return kept }
        guard let made = draw(key) else { return nil }
        if images.count >= limit { images.removeAll() }
        images[key] = made
        drawn += 1
        return made
    }

    static func empty() {
        images.removeAll()
        sprites.removeAll()
        drawn = 0
    }

    private static func spriteSet(_ key: Key) -> SpriteSet {
        let id = SpriteKey(
            square: key.square, scale: key.scale, increasedContrast: key.increasedContrast, theme: key.theme, pieceSet: key.pieceSet)
        if let kept = sprites[id] { return kept }
        let made = PieceLab.render(
            SpriteRequest(
                square: Double(key.square), scale: Double(key.scale), increasedContrast: key.increasedContrast, theme: key.theme,
                pieceSet: key.pieceSet))
        if sprites.count >= 8 { sprites.removeAll() }
        sprites[id] = made
        return made
    }

    private static func mix(_ base: SRGB, toward tint: SRGB, _ share: CGFloat) -> SRGB {
        func channel(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8(min(255, max(0, (CGFloat(a) + (CGFloat(b) - CGFloat(a)) * share).rounded())))
        }
        return SRGB(red: channel(base.red, tint.red), green: channel(base.green, tint.green), blue: channel(base.blue, tint.blue))
    }

    private static func draw(_ key: Key) -> CGImage? {
        let pixels = key.square * key.scale
        let side = pixels * 8
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let colors = key.theme.colors
        let light = colors.squareLight
        let radius = CGFloat(6 * key.scale)
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        let tinted: Set<Square> = Set([key.lastMove?.from, key.lastMove?.to].compactMap { $0 })
        let sprites = spriteSet(key)
        context.interpolationQuality = .high
        for row in 0..<8 {
            for column in 0..<8 {
                // The player's side is at the bottom, as on the board.
                let file = key.side == .white ? column : 7 - column
                let rank = key.side == .white ? 7 - row : row
                guard let square = Square(file: file, rank: rank) else { continue }
                var tone = (file + rank) % 2 == 0 ? colors.squareDark : light
                if tinted.contains(square) {
                    tone = colors.lastMoveMark(onLight: tone == light, landing: square == key.lastMove?.to)
                }
                // Core Graphics counts y up, so the top row is the last one drawn from the bottom.
                let rect = CGRect(x: column * pixels, y: (7 - row) * pixels, width: pixels, height: pixels)
                context.setFillColor(tone.cgColor())
                context.fill(rect)
                if let piece = key.position?.piece(at: square) {
                    context.draw(sprites.piece(piece.kind, PieceSide(piece.side)).image, in: rect)
                }
            }
        }
        return context.makeImage()
    }
}
