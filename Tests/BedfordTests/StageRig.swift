import AppKit
import Board
import Design
import FairPlay
import Foundation
import ImageIO
import Rules
import UniformTypeIdentifiers

@testable import BedfordApp

/// A throwaway harness: the stage over the demo model, laid out in a rectangle with no window, drawn to a still.
@MainActor
struct StageRig {
    let harness: Harness
    let stage: StageView
    let window: NSWindow
    var model: AppModel { harness.model }

    static let outDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("prototype/out/app")

    init(size: CGSize = CGSize(width: 1512, height: 944), scale: CGFloat = 2, appearance: Design.Appearance = .graphite,
         open gameID: String? = nil, signedIn: Bool = true, populated: Bool = true,
         watch watchID: String? = nil, review reviewID: String? = nil, signIn: (any SignInFlow)? = nil,
         policy: LockPolicy = .absolute) async {
        let made = Harness.make(policy: policy, populated: populated, signedIn: signedIn, signIn: signIn)
        harness = made
        await made.model.start()
        if let watchID { _ = await made.model.openWatch(id: watchID) }
        if let reviewID { _ = await made.model.openReview(of: reviewID) }
        if let gameID {
            _ = await made.model.openGame(id: gameID)
            _ = await eventually { made.model.play != nil }
        }
        stage = StageView(model: made.model, frame: CGRect(origin: .zero, size: size))
        stage.appearanceOverride = appearance
        stage.scaleOverride = scale
        stage.reduceMotionOverride = true
        stage.boardView.drivesItself = false
        stage.boardView.soundMuted = true
        stage.boardView.reduceMotionOverride = true
        stage.boardView.increaseContrastOverride = false
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = stage
        stage.layOut(in: CGRect(origin: .zero, size: size))
        stage.sync()
        stage.boardView.loadSpritesNow()
        stage.boardView.advance(by: 2)
    }

    /// Draws the whole tree through Core Animation, as a window would show it.
    func image(scale: CGFloat) -> CGImage? {
        StillCapture.image(of: stage, scale: scale)
    }

    @discardableResult
    func write(_ name: String, scale: CGFloat = 2) throws -> URL {
        try FileManager.default.createDirectory(at: Self.outDirectory, withIntermediateDirectories: true)
        let url = Self.outDirectory.appendingPathComponent(name + ".png")
        guard let image = image(scale: scale),
            let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw StageRigError.noImage }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw StageRigError.noImage }
        return url
    }
}

enum StageRigError: Error { case noImage }
