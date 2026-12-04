import Foundation
import Rules

/// The demo account's older games, and the export's paging over them: `until`, `since`, `sort` and `max` on the
/// time a game was created, as the server reads them.
enum DemoArchive {
    private static func seed(
        _ id: String, _ side: Side, _ opponent: String, _ rating: Int, _ speed: String, _ moves: String, _ status: String,
        _ winner: Side?, _ daysAgo: Int
    ) -> DemoData.FinishedSeed {
        DemoData.FinishedSeed(
            id: id, side: side, opponent: opponent, aiLevel: nil, rating: rating, speed: speed, moves: moves, status: status,
            winner: winner, daysAgo: daysAgo)
    }

    static let older: [DemoData.FinishedSeed] = [
        seed("da01mari", .black, "Marit", 1838, "correspondence", DemoData.najdorf, "resign", .black, 38),
        seed("da02okaf", .white, "Okafor", 1650, "correspondence", DemoData.queensPawn, "draw", nil, 44),
        seed("da03lind", .black, "Lindqvist", 1725, "correspondence", DemoData.ruyLopez, "resign", .white, 52),
        seed("da04bran", .white, "Brandt", 1806, "rapid", DemoData.frenchRapid, "outoftime", .white, 57),
        seed("da05quil", .black, "Quillon", 1702, "correspondence", DemoData.english, "resign", .black, 66),
        seed("da06danv", .white, "Danvers", 1699, "correspondence", DemoData.reti, "mate", .white, 79),
        seed("da07mari", .white, "Marit", 1829, "correspondence", DemoData.ruyLopez, "draw", nil, 91),
        seed("da08vasq", .white, "Vasquez", 1584, "classical", DemoData.queensGambitDeclined, "resign", .white, 104),
        seed("da09sore", .white, "Sorensen", 1771, "correspondence", DemoData.najdorf, "resign", .black, 118),
        seed("da10orie", .black, "Oriel", 1680, "correspondence", DemoData.queensPawn, "outoftime", .black, 133),
        seed("da11mari", .black, "Marit", 1817, "correspondence", DemoData.reti, "resign", .white, 150),
        seed("da12hall", .white, "Halloran", 1795, "blitz", DemoData.english, "resign", .black, 171),
        seed("da13pere", .black, "Pereira", 1690, "correspondence", DemoData.queensGambitDeclined, "draw", nil, 196),
        seed("da14lind", .white, "Lindqvist", 1712, "correspondence", DemoData.frenchRapid, "mate", .white, 224),
    ]

    static func page(_ rows: [[String: Any]], query: [String: String], ids: [String]?) -> Data {
        func created(_ row: [String: Any]) -> Int64 { row["createdAt"] as? Int64 ?? 0 }
        var found = rows.sorted { created($0) > created($1) }
        if let ids {
            found = found.filter { ids.contains($0["id"] as? String ?? "") }
        } else {
            if let until = query["until"].flatMap(Int64.init) { found = found.filter { created($0) < until } }
            if let since = query["since"].flatMap(Int64.init) { found = found.filter { created($0) >= since } }
            if query["sort"] == "dateAsc" { found.reverse() }
            found = Array(found.prefix(max(1, query["max"].flatMap(Int.init) ?? found.count)))
        }
        let lines = found.compactMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        return Data(lines.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n").utf8)
    }
}
