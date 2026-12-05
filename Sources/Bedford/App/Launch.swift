import AppKit
import Design
import FairPlay
import Telemetry

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var shell: StageWindow?
    private var presence: AppPresence?
    let model: AppModel
    var onReady: (@MainActor (StageWindow) -> Void)?
    var pendingFile: URL?
    /// A Lichess return link that relaunched the app waits for the session, which decides what it means.
    var pendingSignInLink: URL?
    /// The launch card, while it shows. The main window waits behind it and appears at the handoff.
    private var splash: SplashController?
    var sessionStarted = false

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchTrace.mark("application did finish launching")
        FocusVisibility.watch()
        Updates.start()
        let shell = StageWindow(model: model)
        LaunchTrace.mark("window and stage built")
        self.shell = shell
        let presence = AppPresence(model: model, shell: shell)
        self.presence = presence
        if Splash.shows(trace: LaunchTrace.isOn, idle: onReady != nil) {
            let splash = SplashController(
                image: Splash.loadImage(), reducesMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            splash.onHandoff = { [weak self] in
                self?.splash = nil
                self?.showMainWindow()
            }
            self.splash = splash
            // The menu is there from the start, so Command-Q and the rest work over the card.
            shell.menu.install()
            splash.start()
        } else {
            showMainWindow()
        }
        // While the card shows, the account, the list and the streams are read, the first screen is laid out and
        // drawn behind it, and the library and the pieces load, so the window opens ready.
        Task {
            await model.startSession()
            presence.sessionStarted()
            LaunchTrace.mark("account and list read")
            sessionStarted = true
            if let link = pendingSignInLink {
                pendingSignInLink = nil
                await model.openSignInLink(link)
            }
            await openPendingFile()
            if LaunchTrace.eager {
                // The order before the first frame was moved ahead of the library, kept so the two can be compared.
                await model.loadLibrary()
                LaunchTrace.mark("library of games loaded")
            }
            shell.stage.sync()
            shell.stage.displayIfNeeded()
            LaunchClock.firstFrame = .now
            LaunchTrace.mark("first frame drawn")
            // The library replays 27 games and the sound loads with the board, so both wait for the first frame.
            if LaunchTrace.isOn { await traceBoard(shell) }
            if !LaunchTrace.eager {
                await model.loadLibrary()
                LaunchTrace.mark("library of games loaded")
            }
            if splash != nil { shell.stage.boardView.loadSpritesNow() }
            if LaunchTrace.isOn { finishTrace() }
            onReady?(shell)
        }
    }

    private func showMainWindow() {
        guard let shell else { return }
        shell.show()
        LaunchClock.windowShown = .now
        LaunchTrace.mark("window shown")
    }

    private func finishTrace() {
        print(LaunchTrace.report())
        fflush(stdout)
        exit(0)
    }

    /// With `--launch-trace`, opens the first game right after the first frame, so the trace shows a board drawn.
    private func traceBoard(_ shell: StageWindow) async {
        if model.isSignedIn, await model.openGame(id: "dm1lowtm") {
            LaunchTrace.mark("game opened")
            shell.stage.sync()
            shell.stage.boardView.loadSpritesNow()
            shell.stage.displayIfNeeded()
            LaunchTrace.mark("game board drawn")
        }
    }

    /// Closing the window puts the board away. Bedford keeps running, so it can say when a move is waiting.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let splash {
            splash.skip()
            return true
        }
        if !flag { presence?.showWindow() }
        return true
    }

    // Cmd-Tab sends no reopen, so coming to the front with the window closed shows it too.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard splash == nil else { return }
        presence?.showWindow()
    }

    /// A quit the player asked for stops once when a placed move would be lost. A log out or a restart is not theirs to stop.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        if let reason, reason != OSType(kAEQuitApplication) { return .terminateNow }
        if model.shouldQuit() { return .terminateNow }
        presence?.showWindow()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { presence?.clearBadge() }
}

/// When the process reached the launcher, so the idle check can say how long a drawn board took.
@MainActor
enum LaunchClock {
    static var start = ContinuousClock.now
    static var windowShown: ContinuousClock.Instant?
    static var firstFrame: ContinuousClock.Instant?
}

/// The one entry the executable calls. Every mode but the plain launch runs on made-up data and never touches the network.
public enum BedfordLauncher {
    @MainActor private static var delegate: AppDelegate?

    @MainActor
    public static func run(arguments: [String]) {
        LaunchClock.start = .now
        let options = LaunchOptions(arguments)
        if let problem = options.problem {
            FileHandle.standardError.write(Data((problem + "\n").utf8))
            exit(2)
        }
        LaunchTrace.isOn = options.trace
        LaunchTrace.eager = options.eager
        LaunchTrace.begin()
        let app = NSApplication.shared
        switch options.mode {
        case .snapshot(let request):
            app.setActivationPolicy(.prohibited)
            finish { await Snapshot.run(request) }
        case .selfPlay:
            app.setActivationPolicy(.prohibited)
            finish { await SelfPlay.run() }
        case .idleCheck:
            launch(app, model: AppModel.demo(), idle: true)
        case .app:
            // A launch trace measures and quits, so it never reaches for the account or sends analytics.
            if !options.trace {
                Telemetry.start(platform: .mac)
                RageClicks.watch()
            }
            AppIconChoice.stored().apply()
            launch(app, model: options.trace ? AppModel.demo() : AppModel.live(), idle: false)
        }
        app.run()
    }

    @MainActor
    private static func finish(after work: @escaping @MainActor () async -> Int32) {
        Task { @MainActor in
            let code = await work()
            fflush(stdout)
            exit(code)
        }
    }

    @MainActor
    private static func launch(_ app: NSApplication, model: AppModel, idle: Bool) {
        let delegate = AppDelegate(model: model)
        Self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        if idle {
            delegate.onReady = { shell in
                Task { @MainActor in
                    let code = await IdleCheck.run(shell: shell)
                    NSApp.dockTile.badgeLabel = nil
                    fflush(stdout)
                    exit(code)
                }
            }
        }
    }
}

struct SnapshotRequest {
    var path: String
    var size: CGSize
    var scale: CGFloat
    var state: String
    var day: Bool
    var pgn: String?
    var theme: BoardTheme?
}

@MainActor
struct LaunchOptions {
    enum Mode {
        case app
        case snapshot(SnapshotRequest)
        case selfPlay
        case idleCheck
    }

    var mode = Mode.app
    var problem: String?
    var trace = false
    var eager = false

    init(_ arguments: [String]) {
        let args = Array(arguments.dropFirst())
        func value(_ flag: String) -> String? {
            guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
            return args[index + 1]
        }
        trace = args.contains("--launch-trace")
        eager = args.contains("--eager-library")
        if args.contains("--selfplay") {
            mode = .selfPlay
        } else if args.contains("--idle-check") {
            mode = .idleCheck
        } else if let path = value("--snapshot") {
            guard let state = value("--state"), Snapshot.states.contains(state) else {
                problem = "Give --state with one of: " + Snapshot.states.joined(separator: ", ")
                return
            }
            let parts = (value("--size") ?? "1512x944").split(separator: "x").compactMap { Double($0) }
            guard parts.count == 2, parts.allSatisfy({ $0 > 0 }) else {
                problem = "Give --size as WxH, such as 1512x944."
                return
            }
            if state.hasPrefix("review-pgn"), value("--pgn") == nil {
                problem = "Give --pgn with the path of a PGN file for --state \(state)."
                return
            }
            let scale = CGFloat(Double(value("--scale") ?? "2") ?? 2)
            mode = .snapshot(SnapshotRequest(
                path: path, size: CGSize(width: parts[0], height: parts[1]), scale: scale, state: state,
                day: args.contains("--day"), pgn: value("--pgn"),
                theme: value("--theme").flatMap(BoardTheme.init(rawValue:))))
        }
    }
}
