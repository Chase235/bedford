import AppKit
import Design
import ImageIO
import UniformTypeIdentifiers

@testable import BedfordApp

/// Draws a view tree offscreen, with no visible window, at a size and a scale. A throwaway harness for the tests.
@MainActor
enum OverlayRender {
    static let outputFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("prototype/out/app")

    static func window(size: CGSize, ink: OverlayInk, install: (NSView) -> Void) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = OverlayView(frame: CGRect(origin: .zero, size: size))
        host.layer?.backgroundColor = ink.cg(.bg)
        window.contentView = host
        window.appearance = NSAppearance(named: ink.appearance == .graphite ? .darkAqua : .aqua)
        install(host)
        host.layoutSubtreeIfNeeded()
        window.setFrameOrigin(CGPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        window.makeFirstResponder(nil)
        window.displayIfNeeded()
        return (window, host)
    }

    static func image(of host: NSView, scale: CGFloat = 2) -> CGImage? {
        host.layoutSubtreeIfNeeded()
        host.window?.displayIfNeeded()
        CATransaction.flush()
        for view in descendants(of: host) { view.displayIfNeeded() }
        let width = Int(host.bounds.width * scale), height = Int(host.bounds.height * scale)
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: host.bounds.height)
        context.scaleBy(x: 1, y: -1)
        host.layer?.render(in: context)
        return context.makeImage()
    }

    static func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    @discardableResult
    static func write(_ image: CGImage, named name: String) -> URL? {
        try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let url = outputFolder.appendingPathComponent(name + ".png")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? url : nil
    }

    /// The share of pixels that are not the first pixel's colour, to tell a drawn image from a blank one.
    static func inkShare(_ image: CGImage) -> Double {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let count = image.width * image.height
        guard count > 0 else { return 0 }
        let first = (bytes[0], bytes[1], bytes[2])
        var different = 0
        let stride = image.bytesPerRow
        for y in 0..<image.height {
            for x in 0..<image.width {
                let offset = y * stride + x * 4
                if (bytes[offset], bytes[offset + 1], bytes[offset + 2]) != first { different += 1 }
            }
        }
        return Double(different) / Double(count)
    }
}
