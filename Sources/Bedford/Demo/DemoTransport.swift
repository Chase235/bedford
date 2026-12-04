import Foundation
import Lichess
import Rules

/// A token store that lives in memory. The demo holds a token so the client treats the player as signed in.
public final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?

    public init(token: String? = nil) { self.token = token }

    public func load() async throws -> String? { lock.withLock { token } }
    public func save(_ token: String) async throws { lock.withLock { self.token = token } }
    public func delete() async throws { lock.withLock { token = nil } }
}

/// A transport that never touches the network. It serves the demo account from recorded shapes.
public final class DemoTransport: Transport, @unchecked Sendable {
    let world: DemoWorld
    private let lock = NSLock()
    private var logged: [String] = []

    private var failing = false

    public init(clock: any Clock<Duration> = ContinuousClock(), populated: Bool = true, fillers: Int = 0) {
        world = DemoWorld(clock: clock, populated: populated, fillers: fillers)
    }

    /// Makes every read of the list fail, as an offline Mac would.
    public func setOffline(_ offline: Bool) { lock.withLock { failing = offline } }

    /// Method and path of every request so far, so a test can count reads.
    public var requests: [String] { lock.withLock { logged } }

    public func count(of prefix: String) -> Int { requests.filter { $0.hasPrefix(prefix) }.count }

    private func note(_ request: URLRequest) -> (method: String, path: String, query: [String: String], body: [String: String]) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let method = request.httpMethod ?? "GET"
        lock.withLock { logged.append("\(method) \(url.path)") }
        var query: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        var body: [String: String] = [:]
        if let data = request.httpBody {
            for pair in String(decoding: data, as: UTF8.self).split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                if parts.count == 2 { body[parts[0]] = parts[1] }
            }
        }
        return (method, url.path, query, body)
    }

    private func response(_ request: URLRequest, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"), statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil
        )!
    }

    /// Matches `api/games/user/:` against the path's parts. `:` takes any one part and returns it.
    private func route(_ method: String, _ pattern: String, _ call: (method: String, path: String), _ parts: [String]) -> [String]? {
        guard call.method == method else { return nil }
        let want = pattern.split(separator: "/").map(String.init)
        guard want.count == parts.count else { return nil }
        var captured: [String] = []
        for (expected, actual) in zip(want, parts) {
            if expected == ":" { captured.append(actual) } else if expected != actual { return nil }
        }
        return captured
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let call = note(request)
        let parts = call.path.split(separator: "/").map(String.init)
        let head = (method: call.method, path: call.path)
        func at(_ method: String, _ pattern: String) -> [String]? { route(method, pattern, head, parts) }
        func ok(_ data: Data) -> (Data, HTTPURLResponse) { (data, response(request, 200)) }
        func reply(_ result: DemoWorld.Reply) -> (Data, HTTPURLResponse) {
            switch result {
            case .ok: return ok(Data(#"{"ok":true}"#.utf8))
            case .error(let status, let text): return (Data("{\"error\":\"\(text)\"}".utf8), response(request, status))
            }
        }
        if at("GET", "api/account") != nil { return ok(await world.account()) }
        if at("GET", "api/account/playing") != nil {
            if lock.withLock({ failing }) { throw LichessError.transport("The connection was lost") }
            return ok(await world.playing())
        }
        if at("POST", "api/token") != nil {
            return ok(Data(#"{"token_type":"Bearer","access_token":"demo-token","expires_in":31536000}"#.utf8))
        }
        if at("GET", "api/games/user/:") != nil, call.query["sort"] != nil { return ok(await world.archive(query: call.query)) }
        if at("POST", "api/games/export/_ids") != nil {
            let ids = String(decoding: request.httpBody ?? Data(), as: UTF8.self).split(separator: ",").map(String.init)
            return ok(await world.archive(query: [:], ids: ids))
        }
        if at("GET", "api/games/user/:") != nil { return ok(await world.finished(max: Int(call.query["max"] ?? "") ?? 10)) }
        if at("DELETE", "api/token") != nil { return (Data(), response(request, 204)) }
        if let c = at("GET", "api/user/:"), let found = DemoPlayers.user(c[0]) { return ok(found) }
        if at("GET", "api/users/status") != nil { return ok(DemoPlayers.status(ids: call.query["ids"] ?? "")) }
        if let c = at("GET", "api/crosstable/:/:") { return ok(DemoPlayers.crosstable(c[0], c[1])) }
        if let c = at("POST", "api/board/game/:/move/:") { return reply(await world.move(id: c[0], uci: c[1])) }
        if let c = at("POST", "api/board/game/:/resign") { return reply(await world.resign(id: c[0])) }
        if let c = at("POST", "api/board/game/:/abort") { return reply(await world.abort(id: c[0])) }
        if let c = at("POST", "api/board/game/:/draw/:") { return reply(await world.draw(id: c[0], accept: c[1] == "yes")) }
        if at("POST", "api/board/game/:/takeback/:") != nil { return ok(Data(#"{"ok":true}"#.utf8)) }
        if let c = at("GET", "api/board/game/:/chat") { return ok(await world.chat(id: c[0])) }
        if let c = at("POST", "api/board/game/:/chat") {
            return reply(await world.say(id: c[0], room: call.body["room"], text: call.body["text"] ?? ""))
        }
        if let c = at("POST", "api/board/game/:/claim-victory") { return reply(await world.claim(id: c[0], win: true)) }
        if let c = at("POST", "api/board/game/:/claim-draw") { return reply(await world.claim(id: c[0], win: false)) }
        if at("POST", "api/board/seek") != nil {
            let side = Self.side(call.body["color"])
            await world.scheduleNewGame(after: .seconds(3)) { await $0.newSeekGame(realTime: false, side: side) }
            return ok(Data(#"{"id":"dmseek01"}"#.utf8))
        }
        if at("POST", "api/challenge/ai") != nil {
            await world.newAIGame(level: Int(call.body["level"] ?? "") ?? 3, side: Self.side(call.body["color"]))
            return ok(Data("{}".utf8))
        }
        if let c = at("POST", "api/challenge/:/accept") { return reply(await world.acceptChallenge(id: c[0])) }
        if let c = at("POST", "api/challenge/:/decline") { return reply(await world.declineChallenge(id: c[0])) }
        if let c = at("POST", "api/challenge/:") {
            let side = Self.side(call.body["color"])
            let user = c[0]
            await world.scheduleNewGame(after: .seconds(2)) { await $0.newChallengeGame(opponent: user, side: side) }
            return ok(Data(Self.outgoingChallenge(to: user).utf8))
        }
        return (Data(#"{"error":"The demo has no such page"}"#.utf8), response(request, 404))
    }

    public func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        let call = note(request)
        let parts = call.path.split(separator: "/").map(String.init)
        let head = (method: call.method, path: call.path)
        func at(_ method: String, _ pattern: String) -> [String]? { route(method, pattern, head, parts) }
        if at("GET", "api/stream/event") != nil { return (response(request, 200), await world.openEvents()) }
        if let c = at("GET", "api/board/game/stream/:") {
            let (status, stream) = await world.gameStream(id: c[0])
            return (response(request, status), stream)
        }
        if at("POST", "api/board/seek") != nil {
            let side = Self.side(call.body["color"])
            let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
            await world.scheduleNewGame(after: .seconds(3)) { world in
                await world.newSeekGame(realTime: true, side: side)
                continuation.finish()
            }
            return (response(request, 200), stream)
        }
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        continuation.yield(#"{"error":"The demo has no such stream"}"#)
        continuation.finish()
        return (response(request, 404), stream)
    }

    private static func side(_ color: String?) -> Side {
        switch color {
        case "black": .black
        case "white": .white
        default: .white
        }
    }

    private static func outgoingChallenge(to user: String) -> String {
        """
        {"id":"dmout001","url":"https://lichess.org/dmout001","status":"created",\
        "challenger":{"name":"demo","id":"demo","rating":1700},"destUser":{"name":"\(user)","id":"\(user.lowercased())","rating":1700},\
        "variant":{"key":"standard","name":"Standard","short":"Std"},"rated":false,"speed":"correspondence",\
        "timeControl":{"type":"correspondence","daysPerTurn":3},"color":"random","finalColor":"white",\
        "perf":{"icon":"","name":"Correspondence"},"direction":"out"}
        """
    }
}
