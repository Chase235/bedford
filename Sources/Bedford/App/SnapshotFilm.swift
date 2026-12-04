import AppKit
import Board

/// The README's film: Kasparov's rook sacrifice against Topalov in Watch, drawn offscreen at 30 frames a second with
/// the board's own motion. `--snapshot folder --state film` writes numbered frames into the folder.
@MainActor
enum SnapshotFilm {
    static let state = "film"
    private static let firstPly = 46
    private static let plies = 8
    private static let rate = 30.0

    static func arrange(_ model: AppModel) async -> Bool {
        await model.loadLibrary()
        model.railView = .watch
        guard let id = model.library.first(where: { $0.id.contains("kasparov-topalov") })?.id,
            await model.openWatch(id: id) == .opened
        else { return false }
        for _ in 0..<firstPly { await model.step(.forward) }
        return true
    }

    static func run(_ request: SnapshotRequest, model: AppModel, stage: StageView) async -> Int32 {
        let folder = URL(fileURLWithPath: request.path)
        let board = stage.boardView
        board.reduceMotionOverride = false
        var frame = 0

        func shoot(_ seconds: Double) -> Bool {
            for _ in 0..<Int(seconds * rate) {
                board.advance(by: 1 / rate)
                board.poseCheckPulses(at: Double(frame) / rate)
                guard let image = StillCapture.image(of: stage, scale: request.scale),
                    (try? Snapshot.write(image, to: folder.appending(path: String(format: "%04d.png", frame)))) != nil
                else { return false }
                frame += 1
            }
            return true
        }

        model.replaySession?.isPlaying = true
        await model.refreshReplay()
        stage.sync()
        stage.record.refresh()
        guard shoot(0.8) else { return 1 }
        for ply in 1...plies {
            // The pulses are removed on the main queue, so a move's frames are drawn without a wait between them.
            _ = await model.replaySession?.player.forward()
            await model.refreshReplay()
            stage.sync()
            stage.record.refresh()
            let check = model.replay?.board.position.isCheck == true
            guard shoot(ply == plies ? 2 : check ? 1.5 : 1) else { return 1 }
        }
        print("wrote \(frame) frames to \(request.path)")
        return 0
    }
}
