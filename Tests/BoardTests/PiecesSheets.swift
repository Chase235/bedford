import Board
import CoreGraphics
import Design
import Foundation
import ImageIO
import Rules
import Testing
import UniformTypeIdentifiers

/// Sheets for looking at the set. They write only when PIECES_SHEETS is set to a folder.
enum PiecesSheets {
    static let kinds: [PieceKind] = [.king, .queen, .rook, .bishop, .knight, .pawn]
    static let colors = ColorTokens.graphite

    /// Rows: light piece on light square, light on dark, dark on light, dark on dark, then a contact shadow row and a lifted row.
    static func sheet(square: Double, scale: Double, shadows: Bool = true) -> CGImage {
        let set = PieceLab.render(SpriteRequest(square: square, scale: scale))
        let rows = shadows ? 6 : 4
        let w = Int((6 * square * scale).rounded()), h = Int((Double(rows) * square * scale).rounded())
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        let spec: [(PieceSide, Bool)] = [(.light, true), (.light, false), (.dark, true), (.dark, false), (.dark, true), (.light, false)]
        for row in 0..<rows {
            let (side, onLight) = spec[row]
            for (col, kind) in kinds.enumerated() {
                let origin = CGPoint(x: Double(col) * square, y: Double(rows - 1 - row) * square)
                ctx.setFillColor((onLight ? colors.squareLight : colors.squareDark).cgColor())
                ctx.fill(CGRect(origin: origin, size: CGSize(width: square, height: square)))
                // Sprite y runs down and the context's runs up, so a lift is a plus and a drop is a minus.
                func place(_ s: Sprite, rise: Double = 0) {
                    let x = origin.x + square / 2 - s.foot.x
                    let y = origin.y + square / 2 - (s.size.height - s.foot.y) + rise
                    ctx.draw(s.image, in: CGRect(x: x, y: y, width: s.size.width, height: s.size.height))
                }
                if row == 4 { place(set.contactShadow(kind), rise: -1) }
                if row == 5 { place(set.castShadow(kind), rise: 0.06 * square - 0.16 * square) }
                place(set.piece(kind, side), rise: row == 5 ? 0.06 * square : 0)
            }
        }
        return ctx.makeImage()!
    }

    static func zoomed(_ image: CGImage, _ k: Int) -> CGImage {
        let ctx = CGContext(
            data: nil, width: image.width * k, height: image.height * k, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width * k, height: image.height * k))
        return ctx.makeImage()!
    }

    static func stack(_ images: [CGImage], gap: Int = 8) -> CGImage {
        let w = images.map(\.width).max()!, h = images.map(\.height).reduce(0, +) + gap * (images.count - 1)
        let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(colors.bg.cgColor())
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var y = h
        for image in images {
            y -= image.height
            ctx.draw(image, in: CGRect(x: 0, y: y, width: image.width, height: image.height))
            y -= gap
        }
        return ctx.makeImage()!
    }

    static func write(_ image: CGImage, _ path: String) {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}

@Suite("Pieces sheets")
struct PiecesSheetWriter {
    @Test("Writes the review sheets when asked")
    func writes() {
        guard let dir = ProcessInfo.processInfo.environment["PIECES_SHEETS"] else { return }
        let zoom = ProcessInfo.processInfo.environment["PIECES_ZOOM"].flatMap { Int($0) }
        func out(_ name: String, _ image: CGImage) {
            PiecesSheets.write(image, "\(dir)/\(name).png")
            if let zoom { PiecesSheets.write(PiecesSheets.zoomed(image, zoom), "\(dir)/zoom-\(name).png") }
        }
        out("pieces-44", PiecesSheets.sheet(square: 44, scale: 2))
        out("pieces-44-1x", PiecesSheets.sheet(square: 44, scale: 1))
        out("pieces-89", PiecesSheets.sheet(square: 89, scale: 2))
        out("pieces-104", PiecesSheets.sheet(square: 104, scale: 2))
        let sizes = [14.0, 16, 21, 28]
        out("pieces-small", PiecesSheets.stack(sizes.map { PiecesSheets.sheet(square: $0, scale: 2, shadows: false) }))
        out("pieces-small-1x", PiecesSheets.stack(sizes.map { PiecesSheets.sheet(square: $0, scale: 1, shadows: false) }))
    }
}
