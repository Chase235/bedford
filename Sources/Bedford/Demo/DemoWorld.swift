import Foundation
import Lichess
import Rules

/// The account the demo serves: eight games in progress, ten finished, one challenge waiting, and the streams.
/// It answers a sent move by showing it at once and then replying a second later on its own clock.
actor DemoWorld {
    struct Game {
        var seed: DemoData.Seed
        var moves: [Move] = []
        var status = "started"
        var winner: Side?
        var mySeconds: Int
        var theirSeconds: Int
        var drawOfferedBy: Side?
        var script: [String]
        var finishedAt: Int64?

        var start: Position { seed.fen.flatMap(Position.init(fen:)) ?? .start }

        var position: Position {
            moves.reduce(start) { $0.applying($1) ?? $0 }
        }

        var isMyTurn: Bool { status == "started" && position.sideToMove == seed.side }
        var isPlayable: Bool { seed.variant == "standard" }
    }

    private let clock: any Clock<Duration>
    private var games: [String: Game] = [:]
    private var order: [String] = []
    private var finishedGames: [DemoData.FinishedSeed] = DemoData.finished
    private var challengePending = true
    private var gameStreams: [String: [UUID: AsyncThrowingStream<String, Error>.Continuation]] = [:]
    private var eventStream: AsyncThrowingStream<String, Error>.Continuation?
    private var eventStreamKey: UUID?
    private var queuedEvents: [String] = []
    private var created = 0
    private let keepAlives: KeepAliveHub
    var words = DemoWords()

    private static let keepAlive = Duration.seconds(7)

    /// `populated` false leaves the account with finished games only. `fillers` adds waiting games, to reach fifty.
    init(clock: any Clock<Duration>, populated: Bool = true, fillers: Int = 0) {
        self.clock = clock
        keepAlives = KeepAliveHub(clock: clock, every: Self.keepAlive)
        challengePending = populated
        var seeds = populated ? DemoData.games : []
        for index in 0..<fillers {
            seeds.append(DemoData.Seed(
                id: String(format: "dmfill%02d", index), side: .white, opponent: "Player \(index + 1)", rating: 1500 + index,
                clock: .correspondence(days: 3), san: ["e4"], mySeconds: 86_400 * 2, theirSeconds: 86_400 * 3 - index * 60
            ))
        }
        for seed in seeds {
            var game = Game(seed: seed, mySeconds: seed.mySeconds, theirSeconds: seed.theirSeconds, script: seed.replies)
            game.moves = DemoSeedMoves.moves(of: seed, from: game.start)
            games[seed.id] = game
            order.append(seed.id)
        }
    }

    // Lists

    func account() -> Data {
        let count = ["all": 212, "rated": 140, "win": 98, "loss": 71, "draw": 43, "playing": order.count]
        return encode([
            "id": DemoData.me, "username": DemoData.me, "createdAt": DemoData.anchor - 90 * 86_400_000,
            "count": count,
        ])
    }

    func playing() -> Data {
        let rows: [[String: Any]] = order.compactMap { games[$0] }.filter { $0.status == "started" }.map(playingRow)
        return encode(["nbMyTurn": rows.filter { $0["isMyTurn"] as? Bool == true }.count, "nowPlaying": rows])
    }

    func finished(max: Int) -> Data {
        let rows = finishedGames.prefix(max).map(finishedRow)
        return Data(rows.map { String(decoding: encode($0), as: UTF8.self) }.joined(separator: "\n").utf8)
    }

    func archive(query: [String: String], ids: [String]? = nil) -> Data {
        DemoArchive.page((finishedGames + DemoArchive.older).map(finishedRow), query: query, ids: ids)
    }

    private func playingRow(_ game: Game) -> [String: Any] {
        let seed = game.seed
        var row: [String: Any] = [
            "fullId": seed.id + "abcd", "gameId": seed.id, "fen": fen(of: game), "color": seed.side.rawValue,
            "lastMove": game.moves.last?.uci ?? "", "source": seed.source, "status": ["id": 20, "name": "started"],
            "variant": ["key": seed.variant, "name": seed.variant == "standard" ? "Standard" : "Chess960"],
            "speed": DemoData.speed(seed.clock), "perf": DemoData.speed(seed.clock), "rated": seed.rated,
            "hasMoved": !game.moves.isEmpty,
            "opponent": ["id": seed.opponent.lowercased(), "username": seed.opponent, "rating": seed.rating],
            "isMyTurn": game.isMyTurn, "secondsLeft": game.mySeconds,
        ]
        if seed.fen != nil, game.moves.isEmpty { row["lastMove"] = "" }
        return row
    }

    private func fen(of game: Game) -> String {
        game.moves.isEmpty ? (game.seed.fen ?? Position.start.fen) : game.position.fen
    }

    private func finishedRow(_ seed: DemoData.FinishedSeed) -> [String: Any] {
        func player(_ side: Side) -> [String: Any] {
            if side == seed.side { return ["user": ["name": DemoData.me, "id": DemoData.me], "rating": 1700] }
            if let level = seed.aiLevel { return ["aiLevel": level, "rating": seed.rating] }
            let name = seed.opponent ?? "Opponent"
            return ["user": ["name": name, "id": name.lowercased()], "rating": seed.rating]
        }
        var row: [String: Any] = [
            "id": seed.id, "rated": false, "variant": "standard", "speed": seed.speed, "perf": seed.speed,
            "createdAt": DemoData.anchor - Int64(seed.daysAgo) * 86_400_000,
            "lastMoveAt": DemoData.anchor - Int64(seed.daysAgo) * 86_400_000 + 3_600_000,
            "status": seed.status, "source": "friend",
            "players": ["white": player(.white), "black": player(.black)], "moves": seed.moves,
        ]
        if let winner = seed.winner { row["winner"] = winner.rawValue }
        return row
    }

    // The event stream

    func openEvents() -> AsyncThrowingStream<String, Error> {
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        let key = UUID()
        eventStream = continuation
        eventStreamKey = key
        if challengePending { continuation.yield(challengeEvent()) }
        for event in queuedEvents { continuation.yield(event) }
        queuedEvents = []
        let hub = keepAlives
        hub.add(continuation, key: key)
        continuation.onTermination = { [weak self] _ in
            hub.drop(key)
            Task { await self?.eventsClosed(key) }
        }
        return stream
    }

    /// A stream opened since this one closed is left alone.
    private func eventsClosed(_ key: UUID) {
        guard eventStreamKey == key else { return }
        eventStream = nil
        eventStreamKey = nil
    }

    private func emit(_ event: [String: Any]) {
        let line = String(decoding: encode(event), as: UTF8.self)
        if let eventStream { eventStream.yield(line) } else { queuedEvents.append(line) }
    }

    private func challengeEvent() -> String {
        let challenge: [String: Any] = [
            "id": DemoData.challengeID, "url": "https://lichess.org/\(DemoData.challengeID)", "status": "created",
            "challenger": ["name": "Maren", "id": "maren", "rating": 1788, "online": true],
            "destUser": ["name": DemoData.me, "id": DemoData.me, "rating": 1700],
            "variant": ["key": "standard", "name": "Standard", "short": "Std"], "rated": true,
            "speed": "correspondence", "timeControl": ["type": "correspondence", "daysPerTurn": 3],
            "color": "random", "finalColor": "white", "perf": ["icon": "", "name": "Correspondence"],
            "direction": "in",
        ]
        return String(decoding: encode(["type": "challenge", "challenge": challenge, "compat": ["bot": false, "board": true]]), as: UTF8.self)
    }

    // A game stream

    func gameStream(id: String) -> (status: Int, stream: AsyncThrowingStream<String, Error>) {
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        guard let game = games[id], game.isPlayable else {
            continuation.yield(#"{"error":"No such game for the Board API"}"#)
            continuation.finish()
            return (404, stream)
        }
        let token = UUID()
        gameStreams[id, default: [:]][token] = continuation
        continuation.yield(String(decoding: encode(gameFull(game)), as: UTF8.self))
        for line in wordsLines(onOpening: id) { continuation.yield(line) }
        let key = UUID()
        let hub = keepAlives
        hub.add(continuation, key: key)
        continuation.onTermination = { [weak self] _ in
            hub.drop(key)
            Task { await self?.dropStream(id, token) }
        }
        return (200, stream)
    }

    private func dropStream(_ id: String, _ token: UUID) {
        gameStreams[id]?[token] = nil
    }

    private func gameFull(_ game: Game) -> [String: Any] {
        let seed = game.seed
        func side(_ color: Side) -> [String: Any] {
            if color == seed.side { return ["id": DemoData.me, "name": DemoData.me, "rating": 1700] }
            return ["id": seed.opponent.lowercased(), "name": seed.opponent, "rating": seed.rating]
        }
        var full: [String: Any] = [
            "id": seed.id, "type": "gameFull", "variant": ["key": "standard", "name": "Standard", "short": "Std"],
            "rated": seed.rated, "createdAt": DemoData.anchor - 3 * 86_400_000, "white": side(.white), "black": side(.black),
            "initialFen": "startpos", "state": state(game),
        ]
        switch seed.clock {
        case .correspondence(let days):
            full["speed"] = "correspondence"
            full["perf"] = ["name": "Correspondence"]
            full["daysPerTurn"] = days
        case .realTime(let initial, let increment):
            full["speed"] = DemoData.speed(seed.clock)
            full["perf"] = ["name": "Rapid"]
            full["clock"] = ["initial": initial, "increment": increment]
        }
        return full
    }

    private func state(_ game: Game) -> [String: Any] {
        let mine = game.mySeconds * 1000, theirs = game.theirSeconds * 1000
        let white = game.seed.side == .white ? mine : theirs
        let black = game.seed.side == .white ? theirs : mine
        var increment = 0
        if case .realTime(_, let value) = game.seed.clock { increment = value }
        var state: [String: Any] = [
            "type": "gameState", "moves": game.moves.map(\.uci).joined(separator: " "), "wtime": white, "btime": black,
            "winc": increment, "binc": increment, "status": game.status,
        ]
        if let winner = game.winner { state["winner"] = winner.rawValue }
        if game.drawOfferedBy == .white { state["wdraw"] = true }
        if game.drawOfferedBy == .black { state["bdraw"] = true }
        return state
    }

    private func push(_ id: String) {
        guard let game = games[id] else { return }
        let line = String(decoding: encode(state(game)), as: UTF8.self)
        for continuation in gameStreams[id].map({ Array($0.values) }) ?? [] { continuation.yield(line) }
    }

    /// Sends one raw line to every open stream of a game.
    func yield(_ line: String, to id: String) {
        for continuation in gameStreams[id].map({ Array($0.values) }) ?? [] { continuation.yield(line) }
    }

    /// Ends a game from outside its moves, as a claim does.
    func end(id: String, status: String, playerWins: Bool) -> Reply {
        guard var game = games[id], game.status == "started" else { return .error(400, "That game is over.") }
        game.status = status
        game.winner = playerWins ? game.seed.side : nil
        games[id] = game
        push(id)
        settle(id)
        return .ok
    }

    // What the player does

    enum Reply: Sendable {
        case ok
        case error(Int, String)
    }

    /// Sets the seconds the list reports for the player, as the server's clock running down would.
    func setSecondsLeft(id: String, _ seconds: Int) {
        games[id]?.mySeconds = seconds
    }

    func move(id: String, uci: String) -> Reply {
        guard var game = games[id], game.status == "started", game.isPlayable else {
            return .error(400, "Not your turn, or game already over")
        }
        guard game.position.sideToMove == game.seed.side else { return .error(400, "Not your turn, or game already over") }
        guard let move = UCI.normalize(uci, in: game.position) else { return .error(400, "That move is not legal.") }
        append(move, to: &game, byPlayer: true)
        games[id] = game
        push(id)
        if game.status != "started" { settle(id) } else { scheduleReply(id) }
        return .ok
    }

    private func append(_ move: Move, to game: inout Game, byPlayer: Bool) {
        game.drawOfferedBy = nil
        game.moves.append(move)
        if case .realTime(_, let increment) = game.seed.clock {
            if byPlayer { game.mySeconds = max(0, game.mySeconds - 4 + increment / 1000) } else {
                game.theirSeconds = max(0, game.theirSeconds - 6 + increment / 1000)
            }
        } else if case .correspondence(let days) = game.seed.clock {
            if byPlayer { game.mySeconds = days * 86_400 } else { game.theirSeconds = days * 86_400 }
        }
        let position = game.position
        if position.isCheckmate {
            game.status = "mate"
            game.winner = position.sideToMove.opposite
        } else if position.isStalemate {
            game.status = "stalemate"
        }
    }

    private func scheduleReply(_ id: String) {
        let clock = self.clock
        Task {
            do { try await clock.sleep(for: .seconds(1)) } catch { return }
            self.reply(id)
        }
    }

    private func reply(_ id: String) {
        guard var game = games[id], game.status == "started", game.position.sideToMove != game.seed.side else { return }
        let position = game.position
        var chosen: Move?
        while chosen == nil, !game.script.isEmpty {
            chosen = position.move(san: game.script.removeFirst())
        }
        if chosen == nil, leaves(id) { return }
        guard let move = chosen ?? position.legalMoves().first else { return }
        append(move, to: &game, byPlayer: false)
        games[id] = game
        push(id)
        if game.status != "started" { settle(id) }
    }

    func resign(id: String) -> Reply {
        guard var game = games[id], game.status == "started" else { return .error(400, "That game is over.") }
        game.status = "resign"
        game.winner = game.seed.side.opposite
        games[id] = game
        push(id)
        settle(id)
        return .ok
    }

    func abort(id: String) -> Reply {
        guard var game = games[id], game.status == "started", game.moves.count < 2 else {
            return .error(400, "This game can no longer be aborted.")
        }
        game.status = "aborted"
        games[id] = game
        push(id)
        settle(id)
        return .ok
    }

    func draw(id: String, accept: Bool) -> Reply {
        guard var game = games[id], game.status == "started" else { return .error(400, "That game is over.") }
        if accept, game.drawOfferedBy == game.seed.side.opposite {
            game.status = "draw"
            games[id] = game
            push(id)
            settle(id)
        } else if accept {
            game.drawOfferedBy = game.seed.side
            games[id] = game
            push(id)
            let clock = self.clock
            Task {
                do { try await clock.sleep(for: .seconds(1)) } catch { return }
                self.declineDraw(id)
            }
        } else {
            game.drawOfferedBy = nil
            games[id] = game
            push(id)
        }
        return .ok
    }

    private func declineDraw(_ id: String) {
        guard var game = games[id], game.drawOfferedBy == game.seed.side else { return }
        game.drawOfferedBy = nil
        games[id] = game
        push(id)
    }

    /// A finished game leaves the list, joins the finished games and sends gameFinish, as the server does.
    private func settle(_ id: String) {
        guard let game = games[id] else { return }
        let seed = game.seed
        finishedGames.insert(
            DemoData.FinishedSeed(
                id: seed.id, side: seed.side, opponent: seed.opponent, aiLevel: nil, rating: seed.rating,
                speed: DemoData.speed(seed.clock),
                moves: sanLine(game), status: game.status, winner: game.winner, daysAgo: 0
            ), at: 0
        )
        order.removeAll { $0 == id }
        emit([
            "type": "gameFinish",
            "game": ["fullId": seed.id + "abcd", "gameId": seed.id, "status": ["id": 30, "name": game.status]]
                .merging(game.winner.map { ["winner": $0.rawValue] } ?? [:]) { first, _ in first },
        ])
        for continuation in gameStreams[id].map({ Array($0.values) }) ?? [] { continuation.finish() }
        gameStreams[id] = nil
    }

    private func sanLine(_ game: Game) -> String {
        var position = game.start
        var texts: [String] = []
        for move in game.moves {
            texts.append(position.san(for: move))
            position = position.applying(move) ?? position
        }
        return texts.joined(separator: " ")
    }

    // Challenges and seeks

    func acceptChallenge(id: String) -> Reply {
        guard id == DemoData.challengeID, challengePending else { return .error(404, "No such challenge") }
        challengePending = false
        startGame(opponent: "Maren", rating: 1788, aiLevel: nil, clock: .correspondence(days: 3), side: .white, rated: true)
        return .ok
    }

    func declineChallenge(id: String) -> Reply {
        guard id == DemoData.challengeID else { return .error(404, "No such challenge") }
        challengePending = false
        return .ok
    }

    func newSeekGame(realTime: Bool, side: Side) {
        startGame(
            opponent: "Quillon", rating: 1725, aiLevel: nil,
            clock: realTime ? .realTime(initialMs: 600_000, incrementMs: 0) : .correspondence(days: 3), side: side, rated: false
        )
    }

    func newChallengeGame(opponent: String, side: Side) {
        startGame(opponent: opponent, rating: 1700, aiLevel: nil, clock: .correspondence(days: 3), side: side, rated: false)
    }

    func newAIGame(level: Int, side: Side) {
        startGame(opponent: "Lichess AI level \(level)", rating: 1500, aiLevel: level, clock: .realTime(initialMs: 600_000, incrementMs: 0), side: side, rated: false)
    }

    private func startGame(opponent: String, rating: Int, aiLevel: Int?, clock: DemoData.Clock, side: Side, rated: Bool) {
        created += 1
        let id = String(format: "dmnew%03d", created)
        var seconds = 86_400 * 3
        if case .realTime(let initial, _) = clock { seconds = initial / 1000 }
        let seed = DemoData.Seed(
            id: id, side: side, opponent: opponent, rating: rating, clock: clock, san: [], mySeconds: seconds,
            theirSeconds: seconds, rated: rated
        )
        let game = Game(seed: seed, mySeconds: seconds, theirSeconds: seconds, script: ["e5", "Nc6"])
        games[id] = game
        order.append(id)
        var info: [String: Any] = [
            "fullId": id + "abcd", "gameId": id, "fen": Position.start.fen, "color": side.rawValue, "lastMove": "",
            "source": "lobby", "status": ["id": 20, "name": "started"], "variant": ["key": "standard", "name": "Standard"],
            "speed": DemoData.speed(clock),
            "perf": DemoData.speed(clock), "rated": rated, "hasMoved": false,
            "opponent": ["id": opponent.lowercased(), "username": opponent, "rating": rating],
            "isMyTurn": side == .white, "secondsLeft": seconds, "compat": ["bot": false, "board": true],
        ]
        if let aiLevel { info["opponent"] = ["ai": aiLevel] }
        emit(["type": "gameStart", "game": info])
        if side == .black { scheduleReply(id) }
    }

    func scheduleNewGame(after delay: Duration, _ make: @escaping @Sendable (DemoWorld) async -> Void) {
        let clock = self.clock
        Task {
            do { try await clock.sleep(for: delay) } catch { return }
            await make(self)
        }
    }

    // Encoding

    private func encode(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}

/// Every open stream is kept alive from one tick that yields straight to each of them, so the demo's idle wakeups stand
/// for one connection's rhythm and a keep-alive costs no hop through an actor.
final class KeepAliveHub: @unchecked Sendable {
    private let lock = NSLock()
    private var streams: [UUID: AsyncThrowingStream<String, Error>.Continuation] = [:]
    private var tick: Task<Void, Never>?
    private let clock: any Clock<Duration>
    private let interval: Duration

    init(clock: any Clock<Duration>, every interval: Duration) {
        self.clock = clock
        self.interval = interval
    }

    func add(_ continuation: AsyncThrowingStream<String, Error>.Continuation, key: UUID) {
        lock.withLock {
            streams[key] = continuation
            guard tick == nil else { return }
            let clock = self.clock, interval = self.interval
            tick = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await clock.sleep(for: interval) } catch { return }
                    self?.send()
                }
            }
        }
    }

    func drop(_ key: UUID) {
        lock.withLock {
            streams[key] = nil
            guard streams.isEmpty else { return }
            tick?.cancel()
            tick = nil
        }
    }

    private func send() {
        let open = lock.withLock { Array(streams.values) }
        for continuation in open { continuation.yield("") }
    }
}
