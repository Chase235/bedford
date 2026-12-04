import Foundation

/// GET /api/user/{username}, the public data of a player. Only `id` and `username` are required.
public struct UserProfile: Codable, Sendable, Hashable {
    public var id: String
    public var username: String
    public var title: String?
    public var perfs: [String: PerfStat]?
    public var createdAt: Int64?
    public var seenAt: Int64?
    public var count: AccountCounts?
    public var disabled: Bool?
    public var tosViolation: Bool?
}

/// One item of GET /api/users/status. Lichess leaves `online` and `playing` out when they are false.
public struct UserStatus: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var title: String?
    public var online: Bool?
    public var playing: Bool?

    public init(id: String, name: String, title: String? = nil, online: Bool? = nil, playing: Bool? = nil) {
        self.id = id
        self.name = name
        self.title = title
        self.online = online
        self.playing = playing
    }
}

/// GET /api/crosstable/{user1}/{user2}: the score of each player, by id, over every game the two have finished.
public struct Crosstable: Codable, Sendable, Hashable {
    public var users: [String: Double]
    public var nbGames: Int

    public init(users: [String: Double], nbGames: Int) {
        self.users = users
        self.nbGames = nbGames
    }

    public func score(of id: String) -> Double? { users[id.lowercased()] }
}

extension LichessClient {
    public func user(_ name: String) async throws -> UserProfile {
        try await read("/api/user/\(Form.escape(name))")
    }

    /// Nil when Lichess knows no such player.
    public func status(of name: String) async throws -> UserStatus? {
        let found: [UserStatus] = try await read("/api/users/status", query: [("ids", name.lowercased())])
        return found.first
    }

    public func crosstable(_ first: String, _ second: String) async throws -> Crosstable {
        try await read("/api/crosstable/\(Form.escape(first))/\(Form.escape(second))")
    }
}
