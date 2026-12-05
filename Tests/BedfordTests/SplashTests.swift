import AppKit
import Design
import Testing

@testable import BedfordApp

@MainActor
@Suite("The launch card")
struct SplashTests {
    @Test("The mark fills slowly and steadily for two seconds, then speeds up to full at three")
    func progress() {
        #expect(Splash.progress(at: -1) == 0)
        #expect(Splash.progress(at: 0) == 0)
        #expect(abs(Splash.progress(at: 1) - Splash.slowShare / 2) < 0.0001)
        #expect(abs(Splash.progress(at: 2) - Splash.slowShare) < 0.0001)
        #expect(Splash.progress(at: 3) == 1)
        #expect(Splash.progress(at: 4) == 1)
        let samples = stride(from: 0.0, through: 3.0, by: 0.05).map { Splash.progress(at: $0) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 })
        let before = (Splash.progress(at: 2) - Splash.progress(at: 1.99)) / 0.01
        let after = (Splash.progress(at: 2.01) - Splash.progress(at: 2)) / 0.01
        #expect(abs(before - after) < 0.02)
        #expect((Splash.progress(at: 3) - Splash.progress(at: 2.9)) > 4 * (Splash.progress(at: 1.1) - Splash.progress(at: 1)))
        #expect(Splash.duration == 3)
    }

    @Test("The card keeps the board's matte: half a square on three sides, corners of 0.35, a deeper foot for the mark")
    func card() {
        let square = Splash.image.height / 8
        #expect(Splash.image == CGSize(width: 840, height: 360))
        #expect(Splash.side == Matte.width * square)
        #expect(Splash.radius == Matte.radius * square)
        #expect(Splash.card.width == Splash.image.width + 2 * Splash.side)
        #expect(Splash.card.height == Splash.side + Splash.image.height + Splash.foot)
        #expect(Splash.colors.matte == BoardTheme.slate.colors.matte)
        #expect(Splash.colors.logo == BoardTheme.slate.colors.logo)
    }

    @Test("The knight stands to the right of the wordmark at its height, and the mark sits centered in the foot")
    func mark() {
        let scene = SplashScene(image: nil)
        let word = scene.wordFrame
        let knight = scene.knightFrame
        #expect(abs(knight.height - word.height) < 0.5)
        #expect(abs(knight.maxY - word.maxY) < 0.5)
        #expect(knight.minX > word.maxX)
        let mark = word.union(knight)
        let foot = scene.footFrame
        #expect(abs(mark.midX - foot.midX) < 0.5)
        #expect(abs(mark.midY - foot.midY) < 0.5)
        #expect(abs(word.height - Splash.markHeight) < 0.5)
    }

    @Test("The fill follows the progress, from empty to the mark's full width")
    func fill() {
        let scene = SplashScene(image: nil)
        scene.show(progress: 0)
        #expect(scene.fillWidth == 0)
        scene.show(progress: 0.5)
        #expect(abs(scene.fillWidth - scene.markWidth / 2) < 0.5)
        scene.show(progress: 1)
        #expect(abs(scene.fillWidth - scene.markWidth) < 0.5)
    }

    @Test("The card hands over once, at the end or on a skip, whichever comes first")
    func handoff() {
        var scheduled: [(TimeInterval, @MainActor () -> Void)] = []
        let controller = SplashController(image: nil, reducesMotion: false) { delay, work in scheduled.append((delay, work)) }
        var handoffs = 0
        controller.onHandoff = { handoffs += 1 }
        controller.start(present: { _ in })
        #expect(scheduled.first?.0 == Splash.duration)
        controller.skip()
        #expect(handoffs == 1)
        scheduled.first?.1()
        #expect(handoffs == 1)
    }

    @Test("The card shows only on a plain launch, never for the launch trace or the idle check")
    func shows() {
        #expect(Splash.shows(trace: false, idle: false))
        #expect(!Splash.shows(trace: true, idle: false))
        #expect(!Splash.shows(trace: false, idle: true))
    }
}

/// Frames of the card for review, written only when BEDFORD_SPLASH_STILLS names a folder.
@MainActor
@Suite("The launch card, drawn")
struct SplashStills {
    @Test("Frames at every twentieth of a second")
    func frames() throws {
        guard let folder = ProcessInfo.processInfo.environment["BEDFORD_SPLASH_STILLS"] else { return }
        let scene = SplashScene(image: Splash.loadImage())
        let size = Splash.window
        for step in 0...60 {
            let t = Splash.duration * Double(step) / 60
            scene.show(progress: Splash.progress(at: t))
            let context = try #require(CGContext(
                data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: 2, y: 2)
            scene.root.render(in: context)
            let image = try #require(context.makeImage())
            let url = URL(fileURLWithPath: folder).appendingPathComponent(String(format: "f%02d.png", step))
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
    }
}
