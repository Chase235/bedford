import AppKit
import FairPlay
import Foundation
import Lichess
import Review

extension AppModel {
    /// The app on made-up data with no network and no account. The rail foot says Demo.
    public static func demo(signedIn: Bool = true, populated: Bool = true) -> AppModel {
        let model = makeDemo(
            settings: MemorySettings(), populated: populated, signedIn: signedIn,
            files: PanelFileChooser(anchor: { NSApp.keyWindow }), clipboard: SystemTextBoard()
        ).model
        model.archive.store = MemoryArchiveStore()
        return model
    }

    /// The demo with every source of time injectable. `timing` drives the request queue, the streams and the
    /// scripted replies, and `clock` is the model's own. Internal, so a policy other than the shipped one is reachable
    /// from tests only.
    static func makeDemo(
        timing: any Clock<Duration> = ContinuousClock(), clock: AppClock = .system,
        settings: any SettingsStore = DefaultsSettings(),
        library: @escaping @Sendable () async throws -> WatchLibrary = { try await WatchLibrary.bundledOffMain() },
        games: (any GameFactory)? = nil, policy: LockPolicy = LockSettings.policy,
        populated: Bool = true, fillers: Int = 0, signedIn: Bool = true, signIn: (any SignInFlow)? = nil, isDemo: Bool = true,
        cloud: CloudEvaluator? = nil, files: any FileChooser = NoFileChooser(), defaults: UserDefaults? = nil,
        clipboard: any TextBoard = MemoryTextBoard()
    ) -> (model: AppModel, transport: DemoTransport, lock: FairPlayLock) {
        let transport = DemoTransport(clock: timing, populated: populated, fillers: fillers)
        let queue = RequestQueue(transport: transport, clock: timing)
        let client = LichessClient(
            config: LichessConfig(appVersion: "demo"), queue: queue, transport: transport,
            tokens: MemoryTokenStore(token: signedIn ? "demo-token" : nil), clock: timing
        )
        let lock = FairPlayLock(policy: policy, now: clock.now)
        let cloud = cloud ?? CloudEvaluator(fetch: { DemoEvaluation.reply(for: $0) })
        let engine = Engine(executableURL: URL(fileURLWithPath: "/nonexistent/engine"))
        var services = AppServices(
            signIn: signIn ?? NoSignIn(), settings: settings, library: library,
            evaluation: EvaluationService(cloud: cloud, engine: engine), cloud: cloud, games: games,
            files: files
        )
        services.lockPolicy = policy
        services.clipboard = clipboard
        let model = AppModel(client: client, lock: lock, clock: clock, services: services, isDemo: isDemo, defaults: defaults)
        return (model, transport, lock)
    }
}
