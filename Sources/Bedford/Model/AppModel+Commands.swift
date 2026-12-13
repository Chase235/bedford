import AppKit
import FairPlay
import Foundation
import Lichess
import Review

extension AppModel {
    /// Every command, with its title, its key and whether it can run now. The menus and the palette read this table.
    public var commands: [AppCommand] {
        CommandID.allCases.map {
            AppCommand(id: $0, title: shelfTitle($0), shortcut: $0.shortcut, isAvailable: isAvailable($0))
        }
    }

    public func command(_ id: CommandID) -> AppCommand? {
        AppCommand(id: id, title: shelfTitle(id), shortcut: id.shortcut, isAvailable: isAvailable(id))
    }

    func isAvailable(_ id: CommandID) -> Bool {
        if let answer = puzzleAvailability(id) { return answer }
        let actions = play?.actions ?? []
        func has(_ kind: GameActionKind) -> Bool { actions.first { $0.kind == kind }?.isEnabled == true }
        let inGame: Bool = { if case .game = surface { return play != nil } else { return false } }()
        let inReplay = replay != nil
        switch id {
        case .newGame, .palette, .settings, .toggleSound, .openFile: return true
        case .toggleRail, .toggleRecord: return !focusIsOn
        case .focus: return focusIsOn || boardIsUp
        case .showGames, .showWatch, .showPuzzles, .showJourneys: return true
        case .journeysLevel: return !journeys.needsOpening
        case .readList: return canRead
        case .findGame: return isSignedIn && archive.isOn
        case .openOverview: return surface != .overview
        case .nextGame, .previousGame: return isSignedIn && list.next(after: currentGameID, reversed: id == .previousGame) != nil
        case .flipBoard: return inGame || inReplay
        case .nextBoardTheme: return surface != .overview
        case .nextView, .previousView: return surface == .overview && railView != .puzzles && railView != .journeys
        case .stepBack: return inGame ? (play?.ply ?? 0) > 0 : inReplay && (replay?.ply ?? 0) > 0
        case .stepToStart: return inGame ? (play?.ply ?? 0) > 0 : inReplay && (replay?.ply ?? 0) > 0
        case .stepForward, .stepToEnd:
            return inGame ? play?.isViewingEarlier == true || play?.tried?.canStepForward == true : inReplay && (replay?.ply ?? 0) < (replay?.plyCount ?? 0)
        case .sendMove: return has(.send) || play?.typed.unique != nil
        case .takeBackMove: return has(.takeBackMove)
        case .playPause: return replay?.mode == .watch
        case .evaluate: return !focusIsOn && replay?.mode == .review && replay?.isEvaluating == false && replay?.depth?.isAnalysing != true
        case .stopEvaluation: return replay?.isEvaluating == true || replay?.evaluation != nil || replay?.depth?.isAnalysing == true
        case .analyseGame: return !focusIsOn && replay?.mode == .review
        case .nextMarked: return replay.flatMap { $0.depth?.nextMarked(after: $0.ply) } != nil
        case .previousMarked: return replay.flatMap { $0.depth?.previousMarked(before: $0.ply) } != nil
        case .offerDraw: return has(.offerDraw)
        case .askTakeback: return has(.askTakeback)
        case .resign: return has(.resign)
        case .abort: return has(.abort)
        case .signIn: if case .signedOut = session { return true } else { return false }
        case .signOut: return isSignedIn && !isDemo
        case .tryLine: return canStartTriedLine
        case .chat: return canChat
        case .gameNote: return canNote
        case .claimWin: return has(.claimWin)
        case .claimDraw: return has(.claimDraw)
        case .copyPGN, .copyFEN: return copyRefusal == nil
        case .aboutOpponent: return isSignedIn && opponentSubject != nil
        case .openRow1, .openRow2, .openRow3, .openRow4, .openRow5, .openRow6, .openRow7, .openRow8, .openRow9:
            return (id.rowNumber ?? 0) <= list.shortcutRows.count
        case .nextPuzzle, .puzzleAnswer: return false
        case .keepGame, .findFamousGame, .copyGame: return shelfAvailable(id)
        }
    }

    private var currentGameID: String? {
        if case .game(let id) = surface { return id }
        return nil
    }

    /// Runs a command if it is available. Commands that open a view are left as a request for the view to take.
    public func run(_ id: CommandID) async {
        guard isAvailable(id) else { return }
        dismissNote()
        if id != .openFile {
            fileNotice = nil
            notice = nil
        }
        switch id {
        case .newGame: viewRequest = .newGame
        case .palette: viewRequest = .palette
        case .settings: viewRequest = .settings
        case .readList: await refresh()
        case .openOverview: await openOverview()
        case .nextGame: await openNextGame()
        case .previousGame: await openNextGame(reversed: true)
        case .openRow1, .openRow2, .openRow3, .openRow4, .openRow5, .openRow6, .openRow7, .openRow8, .openRow9:
            if let number = id.rowNumber { await openRow(number: number) }
        case .focus: toggleFocus()
        case .toggleRail: toggleRail()
        case .toggleRecord: toggleRecord()
        case .flipBoard: flipBoard()
        case .nextBoardTheme: nextBoardTheme()
        case .nextView: stepView(1)
        case .previousView: stepView(-1)
        case .toggleSound:
            setSound(on: !soundIsOn)
            say(soundIsOn ? "Sound on." : "Sound off.")
        case .stepBack: await step(.back)
        case .stepForward: await step(.forward)
        case .stepToStart: await step(.start)
        case .stepToEnd: await step(.end)
        case .sendMove:
            if play?.typed.unique != nil { await commitTyped() } else { await perform(.send) }
        case .takeBackMove: await perform(.takeBackMove)
        case .playPause: await watchPlayPause()
        case .evaluate: await requestEvaluation()
        case .stopEvaluation:
            await stopEvaluation()
            await stopAnalysis()
        case .analyseGame: await toggleAnalysis()
        case .nextMarked: await stepToMarked(forward: true)
        case .previousMarked: await stepToMarked(forward: false)
        case .offerDraw: ask(.offerDraw)
        case .askTakeback: ask(.askTakeback)
        case .resign: await perform(.resign)
        case .abort: await perform(.abort)
        case .signIn: await signIn()
        case .signOut: await signOut()
        case .openFile: await chooseAndOpenFile()
        case .nextPuzzle: await openNextPuzzle()
        case .puzzleAnswer: await showPuzzleAnswer()
        case .tryLine: startTriedLine()
        case .chat: viewRequest = .chat
        case .gameNote: viewRequest = .note
        case .claimWin: await perform(.claimWin)
        case .claimDraw: await perform(.claimDraw)
        case .copyPGN: await copy(.pgn)
        case .copyFEN: await copy(.fen)
        case .aboutOpponent: viewRequest = .opponent
        case .findGame: viewRequest = .findGame
        case .keepGame, .findFamousGame, .copyGame: await runShelf(id)
        case .showGames, .showWatch, .showPuzzles, .showJourneys: await showPlace(id.place)?.value
        case .journeysLevel: await changeJourneysLevel()
        }
    }

    /// The view that asked for a sheet takes the request, which clears it.
    public func takeViewRequest() -> ViewRequest? {
        defer { viewRequest = nil }
        return viewRequest
    }

    // Construction

    /// The app against Lichess. Nothing here runs until a window starts it.
    public static func live() -> AppModel {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let config = LichessConfig(appVersion: version)
        let transport = URLSessionTransport()
        let queue = RequestQueue(transport: transport)
        let client = LichessClient(config: config, queue: queue, transport: transport, tokens: KeychainTokenStore())
        let lock = FairPlayLock(policy: LockSettings.policy)
        let cloud = CloudEvaluator(transport: QueueCloudTransport(queue: queue))
        let engine = Engine(executableURL: engineURL())
        let services = AppServices(
            signIn: WebSignIn(), evaluation: EvaluationService(cloud: cloud, engine: engine),
            cloud: cloud, files: PanelFileChooser(anchor: { NSApp.keyWindow }), notes: FileNotes()
        )
        let model = AppModel(
            client: client, lock: lock, services: services, config: config, defaults: .standard, kept: KeptFile.standard)
        model.archive.store = ArchiveFile.inApplicationSupport()
        return model
    }

    /// The engine lives outside the app bundle: in Application Support where the player puts it, or where
    /// Homebrew installs it. With none found the path stays at the first place, and an evaluation says so.
    static func engineURL() -> URL {
        let support = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())).appendingPathComponent("Bedford")
        if case .success(let found) = Engine.locate(supportFolder: support) { return found }
        return support.appendingPathComponent("engine")
    }
}
