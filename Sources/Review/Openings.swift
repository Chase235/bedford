import FairPlay
import Foundation
import Rules

public struct OpeningName: Sendable, Hashable {
    public let eco: String
    public let name: String
    /// The last ply of the game at which the name was true.
    public let ply: Int
}

/// The names of the lichess-org/chess-openings data set, keyed by position. A name is book knowledge, so the only
/// way to ask for one is with a viewing permit, which no game in progress can hold.
public struct OpeningBook: Sendable {
    /// scalachess core/src/main/scala/opening/OpeningDb.scala lines 32 and 33.
    static let searchMaxPlies = 40
    static let searchMinPieces = 20

    private struct Entry: Sendable {
        let eco: String
        let name: String
    }

    private let entries: [String: Entry]

    public var count: Int { entries.count }

    /// Reads the data set's own rows of `eco`, `name`, `pgn` by playing each line out. A row that does not play from
    /// the start is skipped. This takes seconds, so the app reads the index made from it instead.
    init(tables: [String]) {
        var entries: [String: Entry] = [:]
        var reached: [String: Position] = [:]
        for table in tables {
            for line in table.split(whereSeparator: \.isNewline).dropFirst() {
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard columns.count == 3 else { continue }
                var position: Position? = .start
                var path = ""
                for token in columns[2].split(separator: " ") where token.last != "." {
                    path += " " + token
                    if let known = reached[path] {
                        position = known
                        continue
                    }
                    position = position.flatMap { before in before.move(san: String(token)).flatMap(before.applying) }
                    guard let position else { break }
                    reached[path] = position
                }
                if let position { entries[Self.key(position)] = Entry(eco: String(columns[0]), name: String(columns[1])) }
            }
        }
        self.entries = entries
    }

    /// Reads rows of position, `eco`, `name`, as `index` writes them.
    init(index text: String) {
        var entries: [String: Entry] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 3 else { continue }
            entries[String(columns[0])] = Entry(eco: String(columns[1]), name: String(columns[2]))
        }
        self.entries = entries
    }

    var index: String {
        entries.sorted { $0.key < $1.key }.map { "\($0.key)\t\($0.value.eco)\t\($0.value.name)\n" }.joined()
    }

    /// A position as spec/08 defines it: the pieces, the side to move, the castling rights, and the en passant
    /// square only when a capture there is legal.
    static func key(_ position: Position) -> String {
        let fields = position.fen.split(separator: " ")
        guard fields.count >= 4 else { return position.fen }
        var passant = "-"
        if let target = Square(name: String(fields[3])), position.legalMoves().contains(where: {
            $0.to == target && $0.from.file != target.file && position.piece(at: $0.from)?.kind == .pawn
        }) {
            passant = String(fields[3])
        }
        return "\(fields[0]) \(fields[1]) \(fields[2]) \(passant)"
    }

    private static let shared = Task.detached(priority: .utility) { () -> OpeningBook? in
        guard let file = Bundle.module.url(forResource: "Openings", withExtension: nil)?.appendingPathComponent("index.tsv"),
            let text = try? String(contentsOf: file, encoding: .utf8)
        else { return nil }
        return OpeningBook(index: text)
    }

    /// The bundled book, read once and off the main thread.
    public static func bundled() async -> OpeningBook? {
        await shared.value
    }

    /// The name of the game the permit opens, or nil when it has none or the permit has ended.
    public func name(for permit: ViewingPermit) -> OpeningName? {
        guard permit.isValid else { return nil }
        let found = name(in: permit.record)
        return permit.isValid ? found : nil
    }

    /// The last named position within the first forty plies, as scalachess OpeningDb.scala lines 54 to 62 search.
    func name(in record: GameRecord) -> OpeningName? {
        guard Self.key(record.start) == Self.key(.start) else { return nil }
        var found: OpeningName?
        for (ply, position) in record.positions.prefix(Self.searchMaxPlies + 1).enumerated() {
            if position.pieces.count < Self.searchMinPieces { break }
            if ply > 0, let entry = entries[Self.key(position)] { found = OpeningName(eco: entry.eco, name: entry.name, ply: ply) }
        }
        return found
    }
}
