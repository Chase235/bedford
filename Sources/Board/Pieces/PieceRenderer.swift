import CoreGraphics
import Design
import Foundation
import Rules

/// Flat pieces: vector paths on a 100 unit grid, the theme's fill per side and its ring, rasterized once per request.
enum PieceRenderer {
    /// Squares under this many points get the silhouette alone, with no mane.
    static let contourFloor = 24.0

    static func render(_ request: SpriteRequest) -> SpriteSet {
        let n = max(1, Int((request.square * request.scale).rounded()))
        let detailed = request.square >= contourFloor
        let size = CGSize(width: request.square, height: request.square)
        let foot = CGPoint(x: request.square / 2, y: request.square / 2)
        let kinds = PieceKind.allCases
        let box = Box()
        let contactSpec = Lift.rest.contactShadow!
        let castSpec = Lift.lifted.castShadow!
        // A spec blur is a CSS blur radius, as pli's elevations and the card are, so its gaussian sigma is half of it.
        // A margin of three sigma keeps the blur from being cut, and the foot moves in by the margin.
        let contactSigma = Double(contactSpec.blur) / 2
        let castSigma = Double(castSpec.blur) * request.square / 2
        let contactPad = Int((3 * contactSigma * request.scale).rounded(.up))
        let castPad = Int((3 * castSigma * request.scale).rounded(.up))
        @Sendable func shadowSprite(_ alpha: [Float], _ pad: Int, sigma: Double, opacity: CGFloat) -> Sprite {
            let m = n + 2 * pad
            let side = Double(m) / request.scale
            let shift = Double(pad) / request.scale
            let bytes = shadow(alpha, m, sigma: sigma * request.scale, opacity: Float(opacity))
            return Sprite(
                image: image(bytes, m), size: CGSize(width: side, height: side),
                foot: CGPoint(x: request.square / 2 + shift, y: request.square / 2 + shift))
        }
        DispatchQueue.concurrentPerform(iterations: kinds.count) { i in
            let kind = kinds[i]
            let drawing = PieceShapes.drawing(kind, set: request.pieceSet, small: request.square < BedfordShapes.smallCutBelow)
            let lightBytes = bytes(drawing, .light, n, detailed: detailed, theme: request.theme, increasedContrast: request.increasedContrast)
            let darkBytes = bytes(drawing, .dark, n, detailed: detailed, theme: request.theme, increasedContrast: request.increasedContrast)
            // Both sides share one silhouette, so either one casts the shadow.
            func padded(_ pad: Int) -> [Float] {
                let m = n + 2 * pad
                var a = [Float](repeating: 0, count: m * m)
                for y in 0..<n { for x in 0..<n { a[(y + pad) * m + x + pad] = Float(lightBytes[(y * n + x) * 4 + 3]) / 255 } }
                return a
            }
            box.put(
                kind, light: Sprite(image: image(lightBytes, n), size: size, foot: foot),
                dark: Sprite(image: image(darkBytes, n), size: size, foot: foot),
                contact: shadowSprite(padded(contactPad), contactPad, sigma: contactSigma, opacity: contactSpec.alpha),
                cast: shadowSprite(padded(castPad), castPad, sigma: castSigma, opacity: castSpec.alpha))
        }
        let (pieces, contacts, casts) = (box.pieces, box.contacts, box.casts)
        return SpriteSet(request: request, pieces: pieces, contacts: contacts, casts: casts)
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        var pieces: [String: Sprite] = [:]
        var contacts: [PieceKind: Sprite] = [:]
        var casts: [PieceKind: Sprite] = [:]

        func put(_ kind: PieceKind, light: Sprite, dark: Sprite, contact: Sprite, cast: Sprite) {
            lock.lock()
            defer { lock.unlock() }
            pieces["\(kind.rawValue).light"] = light
            pieces["\(kind.rawValue).dark"] = dark
            contacts[kind] = contact
            casts[kind] = cast
        }
    }

    /// The window of the grid a silhouette shows: the widest piece with a little air, and the baseline just above the foot.
    /// Wide enough for the Bedford king's diamond, whose tip stands at y 5.2.
    static let silhouetteWindow = CGRect(x: 7.5, y: 5, width: 85, height: 85)

    /// One flat fill of the body, with no contour and no marks, in a square image whose side is `points`.
    static func silhouette(_ kind: PieceKind, color: SRGB, points: Double, scale: Double, pieceSet: PieceSet) -> CGImage {
        let n = max(1, Int((points * scale).rounded()))
        var out = [UInt8](repeating: 0, count: n * n * 4)
        out.withUnsafeMutableBytes { buf in
            let ctx = CGContext(
                data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let k = CGFloat(n) / silhouetteWindow.width
            ctx.translateBy(x: 0, y: CGFloat(n))
            ctx.scaleBy(x: k, y: -k)
            ctx.translateBy(x: -silhouetteWindow.minX, y: -silhouetteWindow.minY)
            ctx.setFillColor(color.cgColor())
            ctx.addPath(PieceShapes.drawing(kind, set: pieceSet, small: true).silhouette)
            ctx.fillPath()
        }
        return image(out, n)
    }

    static func bytes(
        _ d: PieceDrawing, _ side: PieceSide, _ n: Int, detailed: Bool, theme: BoardTheme, increasedContrast: Bool
    ) -> [UInt8] {
        let colors = theme.colors
        let light = increasedContrast ? SRGB(hex: 0xFFFFFF) : colors.pieceLight
        let fill = (side == .light ? light : colors.pieceDark).cgColor()
        let mark = (side == .light ? colors.markOnLight : colors.markOnDark).cgColor()
        var out = [UInt8](repeating: 0, count: n * n * 4)
        out.withUnsafeMutableBytes { buf in
            let ctx = CGContext(
                data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: CGFloat(n))
            ctx.scaleBy(x: CGFloat(n) / 100, y: -CGFloat(n) / 100)
            ctx.setFillColor(fill)
            ctx.addPath(d.body)
            ctx.fillPath()
            ctx.setFillColor(colors.ring.cgColor())
            ctx.addPath(d.ring)
            ctx.fillPath()
            guard detailed else { return }
            ctx.setLineCap(.round)
            ctx.setStrokeColor(mark)
            ctx.setLineWidth(PieceShapes.markWeight)
            for line in d.lines { ctx.addPath(line); ctx.strokePath() }
        }
        return out
    }

    static func image(_ bytes: [UInt8], _ n: Int) -> CGImage {
        CGImage(
            width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }


    /// Black, premultiplied: the silhouette blurred by a gaussian of the given sigma at the given opacity.
    /// A wide blur runs on a reduced copy and is scaled back up, which a soft shadow cannot tell from the full size.
    static func shadow(_ alpha: [Float], _ n: Int, sigma: Double, opacity: Float) -> [UInt8] {
        let f = max(1, Int(sigma / 4))
        var out = [UInt8](repeating: 0, count: n * n * 4)
        if f == 1 {
            let a = blur(alpha, n, sigma: sigma)
            for i in 0..<n * n { out[i * 4 + 3] = UInt8((min(1, a[i]) * opacity * 255).rounded()) }
            return out
        }
        let small = (n + f - 1) / f
        let reduced = resample(alpha, from: n, to: small)
        let soft = blur(reduced, small, sigma: sigma / Double(f))
        let full = resample(soft, from: small, to: n)
        for i in 0..<n * n { out[i * 4 + 3] = UInt8((min(1, full[i]) * opacity * 255).rounded()) }
        return out
    }

    /// Alpha in, alpha out, resampled by Core Graphics.
    private static func resample(_ alpha: [Float], from n: Int, to m: Int) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        for i in 0..<n * n { bytes[i * 4 + 3] = UInt8((min(1, alpha[i]) * 255).rounded()) }
        var out = [UInt8](repeating: 0, count: m * m * 4)
        out.withUnsafeMutableBytes { buf in
            let ctx = CGContext(
                data: buf.baseAddress, width: m, height: m, bitsPerComponent: 8, bytesPerRow: m * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(image(bytes, n), in: CGRect(x: 0, y: 0, width: m, height: m))
        }
        return (0..<m * m).map { Float(out[$0 * 4 + 3]) / 255 }
    }

    /// Three box passes make a gaussian.
    private static func blur(_ alpha: [Float], _ n: Int, sigma: Double) -> [Float] {
        var a = alpha
        let width = max(1, Int((sqrt(4 * sigma * sigma + 1)).rounded()) | 1)
        var tmp = [Float](repeating: 0, count: n)
        a.withUnsafeMutableBufferPointer { a in
            tmp.withUnsafeMutableBufferPointer { tmp in
                for _ in 0..<3 {
                    for row in 0..<n { boxPass(a.baseAddress! + row * n, stride: 1, n: n, width: width, tmp: tmp.baseAddress!) }
                    for col in 0..<n { boxPass(a.baseAddress! + col, stride: n, n: n, width: width, tmp: tmp.baseAddress!) }
                }
            }
        }
        return a
    }

    private static func boxPass(_ a: UnsafeMutablePointer<Float>, stride: Int, n: Int, width: Int, tmp: UnsafeMutablePointer<Float>) {
        let r = width / 2
        let scale = 1 / Float(width)
        var sum: Float = 0
        for i in 0..<min(r, n) { sum += a[i * stride] }
        for i in 0..<n {
            if i + r < n { sum += a[(i + r) * stride] }
            if i - r - 1 >= 0 { sum -= a[(i - r - 1) * stride] }
            tmp[i] = sum * scale
        }
        for i in 0..<n { a[i * stride] = tmp[i] }
    }
}
