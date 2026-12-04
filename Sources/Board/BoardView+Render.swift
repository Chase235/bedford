import AppKit
import Design

extension BoardView {
    /// The board drawn offscreen with a margin of clear field, for review images.
    public func renderImage(margin: CGFloat, background: SRGB) -> CGImage? {
        let side = stage.side
        guard side > 0 else { return nil }
        let width = Int(((side + 2 * margin) * scale).rounded())
        guard
            let ctx = CGContext(
                data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(background.cgColor())
        ctx.fill(CGRect(x: 0, y: 0, width: side + 2 * margin, height: side + 2 * margin))
        ctx.translateBy(x: margin, y: margin)
        stage.content.render(in: ctx)
        return ctx.makeImage()
    }
}
