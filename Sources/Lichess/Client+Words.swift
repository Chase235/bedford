import Foundation

/// One line of a game's player room, as the history call returns it. Lichess's own lines carry the user "lichess".
public struct ChatMessage: Codable, Sendable, Hashable {
    public var text: String
    public var user: String

    public init(text: String, user: String) {
        self.text = text
        self.user = user
    }
}

extension LichessClient {
    /// The Board route refuses a longer line whole, so it is cut here.
    public static let chatLimit = 140

    /// The player room of a game, oldest first.
    public func chat(gameID: String) async throws -> [ChatMessage] {
        try decode(try await send("GET", "/api/board/game/\(Form.escape(gameID))/chat"))
    }

    /// Says one line in the player room. Bedford never writes to the spectators.
    public func postChat(gameID: String, text: String) async throws {
        let line = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.chatLimit))
        guard !line.isEmpty else { return }
        _ = try await send(
            "POST", "/api/board/game/\(Form.escape(gameID))/chat", form: [("room", "player"), ("text", line)])
    }

    /// Takes the win once the opponent has been gone for the time the game stream counted down.
    public func claimVictory(gameID: String) async throws {
        _ = try await send("POST", "/api/board/game/\(Form.escape(gameID))/claim-victory")
    }

    /// Takes a draw in place of that win.
    public func claimDraw(gameID: String) async throws {
        _ = try await send("POST", "/api/board/game/\(Form.escape(gameID))/claim-draw")
    }
}
