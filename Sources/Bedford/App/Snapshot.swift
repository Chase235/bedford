import AppKit
import Board
import Design
import FairPlay
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws the whole window content offscreen for a named state, against the demo, and writes a PNG.
@MainActor
enum Snapshot {
    static let states = [
        "overview", "overview-watch", "overview-puzzles", "game", "placed", "sent", "trying", "realtime-low", "ended", "review", "review-evaluated", "review-analysed",
        "review-refused", "review-pgn", "review-pgn-refused", "watch", "new-game", "palette", "settings", "settings-updates", "signed-out", "signing-in", "calm",
        "moves-hidden", "full-screen", "turned", "settings-notify", "puzzle", "chat", "opponent-gone", "opponent",
        "archive", "engine-game", "watch-shelf", "travel-half", "focus", "focus-placed", "focus-clocks", "challenge-armed", "overview-empty", "palette-closed", "puzzle-missed",
    ] + SnapshotMoves.states + [SnapshotFilm.state] + journeyStates
    static let journeyStates = ["journeys", "journeys-forks", "journeys-concept", "journeys-drill", "journeys-hint", "journeys-done", "journeys-review", "journeys-level", "journeys-placement", "journeys-three", "journeys-probe", "journeys-goal", "journeys-own"]

    /// States that need no game in progress, so the lock opens Review and Watch.
    private static let quiet: Set<String> = ["review", "review-evaluated", "review-analysed", "review-pgn", "watch", "puzzle", "engine-game", "watch-shelf", "ask-leave", "overview-empty", "puzzle-missed", SnapshotFilm.state]

    static func run(_ request: SnapshotRequest) async -> Int32 {
        let state = request.state
        let model = AppModel.makeDemo(
            settings: MemorySettings(), populated: !quiet.contains(state), signedIn: state != "signed-out" && state != "signing-in"
        ).model
        model.archive.store = MemoryArchiveStore()
        await model.start()
        if let theme = request.theme { model.setDefaultBoardTheme(theme) }

        let stage = StageView(model: model, frame: CGRect(origin: .zero, size: request.size), settings: OverlaySettings(defaults: nil))
        stage.appearanceOverride = request.day ? .day : .graphite
        stage.scaleOverride = request.scale
        stage.reduceMotionOverride = true
        stage.overlays.reduceMotionOverride = true
        stage.boardView.drivesItself = false
        stage.boardView.soundMuted = true
        stage.boardView.reduceMotionOverride = true
        stage.boardView.increaseContrastOverride = false
        // Only the result's beat runs. Anything longer, such as Review opening by itself, stays unfired.
        stage.schedule = { delay, work in
            if delay == Motion.resultBeat { work() }
            return {}
        }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: request.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = stage
        window.appearance = NSAppearance(named: request.day ? .aqua : .darkAqua)
        stage.layOut(in: CGRect(origin: .zero, size: request.size))

        guard await arrange(state, model: model, stage: stage, pgn: request.pgn) else {
            FileHandle.standardError.write(Data("The state \(state) did not come up.\n".utf8))
            return 1
        }
        for _ in 0..<5 { await Task.yield() }
        stage.sync()
        stage.record.refresh()
        stage.boardView.loadSpritesNow()
        stage.boardView.advance(by: 2)
        stage.sync()
        stage.boardView.advance(by: 2)
        if state == SnapshotFilm.state { return await SnapshotFilm.run(request, model: model, stage: stage) }
        guard let image = render(stage, scale: request.scale) else {
            FileHandle.standardError.write(Data("Nothing was drawn.\n".utf8))
            return 1
        }
        do {
            try write(image, to: URL(fileURLWithPath: request.path))
        } catch {
            FileHandle.standardError.write(Data("Could not write \(request.path).\n".utf8))
            return 1
        }
        withExtendedLifetime(window) {}
        print("wrote \(request.path) \(image.width)x\(image.height)")
        return 0
    }

    private static func arrange(_ state: String, model: AppModel, stage: StageView, pgn: String?) async -> Bool {
        switch state {
        case "overview", "signed-out", "overview-empty":
            return true
        case "signing-in":
            model.session = .signingIn
            return true
        case "palette-closed":
            guard await open("dm1lowtm", model) else { return false }
            stage.sync()
            stage.overlays.present(.palette)
            (stage.overlays.card as? PaletteCard)?.type("evaluate")
            return true
        case "puzzle-missed":
            await model.loadLibrary()
            guard await model.openNextPuzzle() == .opened, let run = model.puzzles.run, let position = run.positions.last,
                let wrong = position.legalMoves().first(where: { $0 != run.puzzle.record.moves[1].move })
            else { return false }
            await model.puzzleMove(wrong)
            return model.puzzles.state != nil
        case "overview-watch":
            model.railView = .watch
            return true
        case let journeys where journeys.hasPrefix("journeys"):
            return await arrangeJourneys(journeys, model)
        case "challenge-armed":
            return SnapshotArmed.arrange(stage)
        case "overview-puzzles":
            model.railView = .puzzles
            return true
        case "settings-updates":
            Updates.checkOverride = {}
            return await arrange("settings", model: model, stage: stage, pgn: pgn)
        case "game", "calm", "moves-hidden", "full-screen", "turned", "palette", "settings", "settings-notify":
            guard await open("dm1lowtm", model) else { return false }
            if state == "calm" { model.toggleRail() }
            if state == "moves-hidden" { model.toggleRecord() }
            if state == "full-screen" { model.setFullScreen(true) }
            if state == "turned" { model.flipBoard() }
            stage.sync()
            if state == "palette" { stage.overlays.present(.palette) }
            if state == "settings" { stage.overlays.present(.settings) }
            if state == "settings-notify" {
                await model.setNotifications(true)
                stage.overlays.present(.settings)
            }
            return true
        case "travel-half":
            guard await open("dm1lowtm", model) else { return false }
            stage.sync()
            stage.layoutSubtreeIfNeeded()
            return stage.previewTravel(at: 0.5, of: "dm1lowtm")
        case "focus", "focus-placed", "focus-clocks":
            guard await open(state == "focus-clocks" ? "dm0rapid" : "dm1lowtm", model) else { return false }
            model.toggleFocus()
            guard state == "focus-placed" else { return true }
            guard let move = model.play?.board.position.move(san: "Qd2") else { return false }
            await model.place(move)
            return await settle { model.play?.board.placedMove != nil }
        case "placed", "sent":
            guard await open("dm1lowtm", model), let move = model.play?.board.position.move(san: "Qd2") else { return false }
            await model.place(move)
            guard await settle({ model.play?.board.placedMove != nil }) else { return false }
            if state == "sent" {
                await model.sendPlaced()
                _ = await settle({ model.play?.board.placedMove == nil })
            }
            return true
        case "trying":
            return await SnapshotTryLine.arrange(model)
        case "realtime-low":
            guard await open("dm0rapid", model) else { return false }
            stage.now = { .now + .seconds(620) }
            stage.sync()
            stage.refreshClocks()
            return true
        case "ended":
            guard await open("dm0rapid", model) else { return false }
            await model.perform(.resign)
            return await settle({ model.play?.result != nil })
        case "review", "review-evaluated":
            guard await model.openReview(of: "df01legl") == .opened else { return false }
            await model.step(.back)
            await model.step(.back)
            if state == "review-evaluated" {
                await model.requestEvaluation()
                return await settle({ model.replay?.evaluation != nil })
            }
            return true
        case "review-analysed":
            guard await model.openReview(of: "df01legl") == .opened else { return false }
            await model.analyseGame()
            guard await settle({ model.replay?.depth?.accuracy != nil && model.replay?.depth?.opening != nil }) else { return false }
            await model.stepToMarked(forward: false)
            return true
        case "review-refused":
            // The lock keeps Review closed while other games are in progress, and the status line says why.
            guard await open("dm0rapid", model) else { return false }
            await model.perform(.resign)
            guard await settle({ model.play?.result != nil }) else { return false }
            if case .refused = await model.openReview(of: "dm0rapid") { return true }
            return false
        case "review-pgn", "review-pgn-refused":
            // The file opens at its last move, or the lock refuses it and the rail's foot says why.
            guard let path = pgn else { return false }
            let outcome = await model.openPGN(file: URL(fileURLWithPath: path))
            if state == "review-pgn" { return outcome == .opened }
            if case .refused = outcome { return true }
            return false
        case "watch":
            await model.loadLibrary()
            model.railView = .watch
            guard let id = model.library.first?.id, await model.openWatch(id: id) == .opened else { return false }
            for _ in 0..<12 { await model.step(.forward) }
            return true
        case "puzzle":
            return await arrangePuzzle(model)

        case "watch-shelf":
            // One game kept and open, so the list shows Kept over This month and the foot shows Copy game.
            await model.loadLibrary()
            model.railView = .watch
            guard let id = model.shelf.first, await model.openWatch(id: id) == .opened else { return false }
            await model.toggleKeep()
            for _ in 0..<12 { await model.step(.forward) }
            return true
        case "new-game":
            stage.overlays.present(.newGame)
            return true
        case "chat", "opponent-gone":
            return await WordsStill.arrange(state, model: model, stage: stage)
        case "opponent":
            guard await open("dm1lowtm", model) else { return false }
            return await OpponentCard.present(on: stage)
        case "archive":
            // A game is in progress behind the card: the rows are names, results and dates, so they may show.
            guard await open("dm1lowtm", model) else { return false }
            await model.archive.task?.value
            stage.sync()
            stage.overlays.present(.archive)
            return !model.archive.rows.isEmpty
        case "engine-game":
            return await model.showEngineGameDemo()
        case SnapshotFilm.state:
            return await SnapshotFilm.arrange(model)
        case _ where SnapshotMoves.states.contains(state):
            return await SnapshotMoves.arrange(state, model: model, stage: stage)
        default:
            return false
        }
    }

    private static func open(_ id: String, _ model: AppModel) async -> Bool {
        guard await model.openGame(id: id) else { return false }
        return await settle { model.play != nil }
    }

    /// Waits for the model's own tasks to land, up to a few seconds.
    static func settle(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private static func render(_ stage: StageView, scale: CGFloat) -> CGImage? {
        StillCapture.image(of: stage, scale: scale)
    }

    static func write(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// Draws a view offscreen and hands back pixels in sRGB, so a token's value is the value in the file. AppKit draws
/// into a calibrated bitmap, which holds every token converted to Generic RGB and so darker, and the draw into an
/// sRGB context undoes that conversion.
@MainActor
enum StillCapture {
    static func image(of view: NSView, scale: CGFloat) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let size = view.bounds.size
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let drawn = { rep.size = size; view.cacheDisplay(in: view.bounds, to: rep); return rep.cgImage }(),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(drawn, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
