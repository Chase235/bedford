import ChessCore
import Foundation
import Synchronization

/// One move of a recorded game with what the score says about it.
public struct RecordedMove: Sendable, Hashable {
    public var move: Move
    public var san: String
    /// Time left on the mover's clock after the move. Nil when the score has none for this move.
    public var clock: Duration?
    /// The text of an eval comment, such as "0.3" or "#3", kept as written.
    public var evaluation: String?
    /// Free text left once the clock and eval commands are taken out.
    public var comment: String?

    public init(move: Move, san: String, clock: Duration? = nil, evaluation: String? = nil, comment: String? = nil) {
        self.move = move
        self.san = san
        self.clock = clock
        self.evaluation = evaluation
        self.comment = comment
    }
}

public enum PGNError: Error, Sendable, Equatable {
    case illegalMove(ply: Int)
    case parse(String)
}

/// A game as a score: tags, a starting position and moves. `positions[0]` is the start and `positions[n]` follows move n.
public struct GameRecord: Sendable, Hashable {
    public var tags: [String: String]
    public var start: Position
    public var moves: [RecordedMove]
    public let positions: [Position]

    /// Replays the moves once. Throws when one is not legal.
    public init(tags: [String: String], start: Position, moves: [RecordedMove]) throws {
        var positions = [start]
        for (index, recorded) in moves.enumerated() {
            guard let next = positions[index].applying(recorded.move) else { throw PGNError.illegalMove(ply: index + 1) }
            positions.append(next)
        }
        self.tags = tags
        self.start = start
        self.moves = moves
        self.positions = positions
    }
}

/// Replaying a score is slow, and the same few scores come back: a game opened again, a library read twice.
private enum ParsedText {
    static let largest = 64_000
    static let capacity = 256
    static let held = Mutex<[String: [GameRecord]]>([:])
}

public enum PGN {
    /// Reads every game in `text`. Clock comments `[%clk h:mm:ss]` and eval comments `[%eval x]` fill the move fields.
    public static func parse(_ text: String) throws -> [GameRecord] {
        guard text.utf8.count <= ParsedText.largest else { return try parseAll(text) }
        if let known = ParsedText.held.withLock({ $0[text] }) { return known }
        let records = try parseAll(text)
        ParsedText.held.withLock { held in
            if held.count >= ParsedText.capacity { held.removeAll(keepingCapacity: true) }
            held[text] = records
        }
        return records
    }

    private static func parseAll(_ text: String) throws -> [GameRecord] {
        let games: [PGNGame]
        do { games = try PGNSerializer().games(from: text) } catch { throw PGNError.parse(String(describing: error)) }
        return try games.map { game in
            var tags: [String: String] = [:]
            for pair in game.tagPairs { tags[pair.name] = pair.value }
            var position = Position(core: game.initialPosition)
            var moves: [RecordedMove] = []
            for record in game.moveRecords {
                let move = Move(record.move)
                let commands = Commands(comments: record.comments)
                moves.append(RecordedMove(
                    move: move, san: position.san(for: move),
                    clock: commands.clock, evaluation: commands.evaluation, comment: commands.rest
                ))
                guard let next = position.applying(move) else { throw PGNError.illegalMove(ply: moves.count) }
                position = next
            }
            return try GameRecord(tags: tags, start: Position(core: game.initialPosition), moves: moves)
        }
    }

    /// Writes games as PGN with the seven tag roster first, then other tags in name order.
    public static func write(_ records: [GameRecord]) -> String {
        records.map(write).joined(separator: "\n\n") + "\n"
    }

    private static func write(_ record: GameRecord) -> String {
        var tags = record.tags
        for name in roster where tags[name] == nil { tags[name] = name == "Result" ? "*" : "?" }
        if record.start != .start, tags["FEN"] == nil {
            tags["FEN"] = record.start.fen
            tags["SetUp"] = "1"
        }
        let others = tags.keys.filter { !roster.contains($0) }.sorted()
        let header = (roster + others).map { "[\($0) \"\(escape(tags[$0] ?? ""))\"]" }.joined(separator: "\n")

        var tokens: [String] = []
        for (index, recorded) in record.moves.enumerated() {
            let before = record.positions[index]
            let afterComment = index > 0 && commentText(for: record.moves[index - 1]) != nil
            if before.sideToMove == .white {
                tokens.append("\(before.fullMoveNumber).")
            } else if index == 0 || afterComment {
                tokens.append("\(before.fullMoveNumber)...")
            }
            tokens.append(recorded.san)
            if let comment = commentText(for: recorded) { tokens.append(comment) }
        }
        tokens.append(tags["Result"] ?? "*")
        return header + "\n\n" + wrap(tokens, width: 80)
    }

    private static let roster = ["Event", "Site", "Date", "Round", "White", "Black", "Result"]

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func commentText(for move: RecordedMove) -> String? {
        var parts: [String] = []
        if let evaluation = move.evaluation { parts.append("[%eval \(evaluation)]") }
        if let clock = move.clock { parts.append("[%clk \(clockText(clock))]") }
        if let comment = move.comment, !comment.isEmpty { parts.append(comment) }
        return parts.isEmpty ? nil : "{ " + parts.joined(separator: " ") + " }"
    }

    private static func clockText(_ clock: Duration) -> String {
        let total = Double(clock.components.seconds) + Double(clock.components.attoseconds) / 1e18
        let tenths = Int((total * 10).rounded())
        let whole = tenths / 10
        let fraction = tenths % 10 == 0 ? "" : ".\(tenths % 10)"
        func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return "\(whole / 3600):\(pad(whole / 60 % 60)):\(pad(whole % 60))\(fraction)"
    }

    private static func wrap(_ tokens: [String], width: Int) -> String {
        var lines: [String] = [], line = ""
        for token in tokens {
            if !line.isEmpty, line.count + 1 + token.count > width {
                lines.append(line)
                line = token
            } else {
                line += line.isEmpty ? token : " " + token
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines.joined(separator: "\n")
    }

    /// The clock and eval commands found in a move's comments, and the text left over.
    private struct Commands {
        var clock: Duration?
        var evaluation: String?
        var rest: String?

        init(comments: [String]) {
            var leftover: [String] = []
            for comment in comments {
                var text = comment
                while let open = text.range(of: "[%"), let close = text[open.upperBound...].firstIndex(of: "]") {
                    let body = text[open.upperBound..<close]
                    let name = body.prefix { !$0.isWhitespace }
                    let argument = body.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
                    if name == "clk" { clock = Commands.parseClock(argument) }
                    if name == "eval" { evaluation = argument }
                    text.removeSubrange(open.lowerBound...close)
                }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { leftover.append(trimmed) }
            }
            rest = leftover.isEmpty ? nil : leftover.joined(separator: " ")
        }

        static func parseClock(_ text: String) -> Duration? {
            let parts = text.split(separator: ":").map(String.init)
            guard (2...3).contains(parts.count), let seconds = Double(parts[parts.count - 1]),
                  let minutes = Int(parts[parts.count - 2]) else { return nil }
            let hours = parts.count == 3 ? Int(parts[0]) : 0
            guard let hours else { return nil }
            return .seconds(Double(hours * 3600 + minutes * 60) + seconds)
        }
    }
}
