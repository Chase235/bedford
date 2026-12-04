import AppKit
import Board
import Design
import Rules

/// The board with the app's part drawn beside it: the field, the module margin, the coordinates, a caption.
@MainActor
func framed(_ rig: Rig, caption: String? = nil) -> CGImage {
    let q = CGFloat(rig.q)
    let margin = q / 2
    let tokens = rig.appearance.colors
    guard let board = rig.view.renderImage(margin: margin, background: tokens.bg) else { fatalError("no image") }
    let n = board.width
    let ctx = CGContext(
        data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.draw(board, in: CGRect(x: 0, y: 0, width: n, height: n))
    ctx.scaleBy(x: rig.scale, y: rig.scale)
    let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let coordinate = rig.appearance == .day ? tokens.textDim : tokens.textFaint
    let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: NSColor(srgbRed: CGFloat(coordinate.red) / 255, green: CGFloat(coordinate.green) / 255, blue: CGFloat(coordinate.blue) / 255, alpha: 1),
    ]
    func draw(_ text: String, centeredAt p: CGPoint) {
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2), withAttributes: attributes)
    }
    for (column, file) in rig.view.filesLeftToRight.enumerated() {
        draw(String(Array("abcdefgh")[file]), centeredAt: CGPoint(x: margin + (CGFloat(column) + 0.5) * q, y: margin / 2))
    }
    for (row, rank) in rig.view.ranksTopToBottom.enumerated() {
        draw(String(rank + 1), centeredAt: CGPoint(x: margin / 2, y: margin + (7.5 - CGFloat(row)) * q))
    }
    if let caption {
        let text = NSAttributedString(
            string: caption,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor(srgbRed: CGFloat(tokens.textDim.red) / 255, green: CGFloat(tokens.textDim.green) / 255, blue: CGFloat(tokens.textDim.blue) / 255, alpha: 1),
            ])
        text.draw(at: CGPoint(x: margin, y: margin + q * 8 + margin / 2 - 8))
    }
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

/// Images side by side or stacked on a field of the palette's `bg`.
@MainActor
func sheet(_ images: [CGImage], appearance: Design.Appearance, columns: Int) -> CGImage {
    let rows = (images.count + columns - 1) / columns
    let w = images.map(\.width).max() ?? 0, h = images.map(\.height).max() ?? 0
    let ctx = CGContext(
        data: nil, width: w * columns, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    ctx.setFillColor(appearance.colors.bg.cgColor())
    ctx.fill(CGRect(x: 0, y: 0, width: w * columns, height: h * rows))
    for (i, image) in images.enumerated() {
        let x = (i % columns) * w, y = (rows - 1 - i / columns) * h
        ctx.draw(image, in: CGRect(x: x, y: y, width: image.width, height: image.height))
    }
    return ctx.makeImage()!
}
