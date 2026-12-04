import Lichess

/// The calls a live game makes. `LichessClient` conforms, and tests drive a game with a fake.
public protocol GameWire: Sendable {
    /// The game stream for `id`, reopened when it dies. Every opening starts with the whole game.
    func gameStream(id: String) async -> AsyncThrowingStream<GameStreamEvent, Error>
    func playMove(gameID: String, uci: String) async throws
    func draw(gameID: String, accept: Bool) async throws
    func takeback(gameID: String, accept: Bool) async throws
    func resign(gameID: String) async throws
    func abort(gameID: String) async throws
}

extension LichessClient: GameWire {
    public func gameStream(id: String) async -> AsyncThrowingStream<GameStreamEvent, Error> {
        gameEventsReopening(id: id)
    }

    public func playMove(gameID: String, uci: String) async throws {
        try await move(gameID: gameID, uci: uci, offeringDraw: false)
    }
}
