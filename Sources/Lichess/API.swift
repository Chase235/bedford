import Foundation

public struct LichessConfig: Sendable, Hashable {
    public let baseURL = URL(string: "https://lichess.org")!
    public let clientID = "bedford.board"
    public let redirectURI = "app.bedford://oauth"
    public let scope = "board:play"
    public var appVersion: String

    public init(appVersion: String = "0") {
        self.appVersion = appVersion
    }

    public func userAgent(username: String?) -> String {
        username.map { "Bedford/\(appVersion) (\($0))" } ?? "Bedford/\(appVersion)"
    }
}

public enum LichessError: Error, Sendable, Equatable {
    case notSignedIn
    case unauthorized
    case rateLimited(retryAfter: Duration)
    case http(status: Int, message: String?)
    case decoding(String)
    case transport(String)
    case streamDead
    /// A second event stream was asked for while one is open. Lichess would close the first.
    case eventStreamAlreadyOpen
}

public protocol Transport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Opens a stream once the response headers arrive. Lines are raw, so the blank keep-alive line is delivered.
    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>)
}

public protocol TokenStore: Sendable {
    func load() async throws -> String?
    func save(_ token: String) async throws
    func delete() async throws
}
