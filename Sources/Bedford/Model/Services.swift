import FairPlay
import Foundation
import Game
import Lichess
import Review
import Rules

/// The one place the lock's policy is read from.
enum LockSettings {
    static let policy = LockPolicy.position
}

/// Lets Review's cloud requests go through the Lichess request queue, so they wait their turn and obey a 429 hold.
public struct QueueCloudTransport: CloudEvaluationTransport {
    private let queue: RequestQueue

    public init(queue: RequestQueue) { self.queue = queue }

    public func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return try await queue.send(request, priority: .normal)
    }
}

/// What the model needs to open a game. Tests replace it to count opens and closes.
public protocol GameFactory: Sendable {
    func live(id: String, side: Side, secondsLeft: Int?, readAt: ContinuousClock.Instant) async -> any GameSource
    func local(start: Position, side: Side) async -> any GameSource
}

public struct LiveGameFactory: GameFactory {
    private let client: LichessClient
    private let lock: FairPlayLock
    private let now: @Sendable () -> ContinuousClock.Instant

    public init(client: LichessClient, lock: FairPlayLock, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.client = client
        self.lock = lock
        self.now = now
    }

    public func live(id: String, side: Side, secondsLeft: Int?, readAt: ContinuousClock.Instant) async -> any GameSource {
        let game = LichessGame(gameID: id, wire: client, lock: lock, playerSide: side, now: now)
        if let secondsLeft { await game.supplySecondsLeft(secondsLeft, readAt: readAt) }
        return game
    }

    public func local(start: Position, side: Side) async -> any GameSource {
        LocalGame(start: start, playerSide: side)
    }
}

/// The collaborators the model is given, so a test or the demo can swap any of them.
public struct AppServices: Sendable {
    public var signIn: any SignInFlow
    public var settings: any SettingsStore
    public var library: @Sendable () async throws -> WatchLibrary
    public var evaluation: EvaluationService?
    public var cloud: CloudEvaluator?
    public var games: (any GameFactory)?
    public var files: any FileChooser
    public var coin: @Sendable () -> Side
    /// Notes stay in memory unless the app itself hands in the file on this Mac.
    public var notes: any NoteStore
    /// The rule Settings names. Only the demo sets it, to the lock it was built with.
    public var lockPolicy = LockSettings.policy
    public var clipboard: any TextBoard = SystemTextBoard()

    public init(
        signIn: any SignInFlow, settings: any SettingsStore = DefaultsSettings(),
        library: @escaping @Sendable () async throws -> WatchLibrary = { try await WatchLibrary.bundledOffMain() },
        evaluation: EvaluationService? = nil, cloud: CloudEvaluator? = nil, games: (any GameFactory)? = nil,
        files: any FileChooser = NoFileChooser(),
        coin: @escaping @Sendable () -> Side = { Bool.random() ? .white : .black },
        notes: any NoteStore = MemoryNotes()
    ) {
        self.signIn = signIn
        self.settings = settings
        self.library = library
        self.evaluation = evaluation
        self.cloud = cloud
        self.games = games
        self.files = files
        self.coin = coin
        self.notes = notes
    }
}

/// Used where no sign-in can happen, which is the demo.
struct NoSignIn: SignInFlow {
    func authorize(config: LichessConfig) async throws -> SignInGrant { throw SignInError.cancelled }
}
