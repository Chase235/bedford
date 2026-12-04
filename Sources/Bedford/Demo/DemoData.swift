import Foundation
import Rules

/// The recorded shapes of a small believable account. Every game is written in SAN and checked against the rules library.
enum DemoData {
    static let me = "demo"
    /// Milliseconds on the wire. The games below are anchored here so a list read looks the same each time.
    static let anchor: Int64 = 1_795_000_000_000

    enum Clock: Sendable {
        case correspondence(days: Int)
        case realTime(initialMs: Int, incrementMs: Int)
    }

    struct Seed: Sendable {
        var id: String
        var side: Side
        var opponent: String
        var rating: Int
        var clock: Clock
        var san: [String]
        /// Seconds on the player's clock, and on the opponent's.
        var mySeconds: Int
        var theirSeconds: Int
        var variant = "standard"
        var fen: String?
        var replies: [String] = []
        var source = "friend"
        var rated = false
    }

    static let najdorf = "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6 Be3 e5 Nb3 Be6"
    static let queensGambitDeclined = "d4 Nf6 c4 e6 Nc3 Bb4 e3 O-O Bd3 d5 Nf3 c5 O-O"
    static let ruyLopez = "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3"
    static let english = "c4 e5 Nc3 Nf6 g3 d5 cxd5 Nxd5 Bg2 Nb6"
    static let reti = "Nf3 d5 g3 Nf6 Bg2 e6 O-O Be7 d3 O-O Nbd2 c5 e4 Nc6"
    static let queensPawn = "d4 d5 c4 e6 Nc3 Nf6 Bg5 Be7 e3 O-O Nf3 h6 Bh4 b6 cxd5"
    static let frenchRapid = "e4 e6 d4 d5 Nc3 Bb4 e5 c5 a3 Bxc3+ bxc3 Ne7"

    /// In the server's urgency order: real time first, then the player's move by least time, then the rest.
    static let games: [Seed] = [
        Seed(
            id: "dm0rapid", side: .white, opponent: "Brandt", rating: 1812,
            clock: .realTime(initialMs: 900_000, incrementMs: 10_000), san: san(frenchRapid), mySeconds: 668,
            theirSeconds: 702, replies: ["O-O", "Nbc6"], source: "lobby", rated: true
        ),
        Seed(
            id: "dm7ishid", side: .white, opponent: "Ishida", rating: 1760,
            clock: .realTime(initialMs: 60_000, incrementMs: 0), san: san("e4 c5 Nf3"), mySeconds: 45,
            theirSeconds: 52, source: "lobby"
        ),
        Seed(
            id: "dm1lowtm", side: .white, opponent: "Marit", rating: 1842, clock: .correspondence(days: 3),
            san: san(najdorf), mySeconds: 5 * 3600 + 40 * 60, theirSeconds: 2 * 86_400 + 3600,
            replies: ["Nbd7", "Be7", "O-O"], rated: true
        ),
        Seed(
            id: "dm2danve", side: .white, opponent: "Danvers", rating: 1704, clock: .correspondence(days: 3),
            san: san(reti), mySeconds: 86_400 + 3 * 3600, theirSeconds: 2 * 86_400, replies: ["Bf5", "Qe7"]
        ),
        Seed(
            id: "dm3okafo", side: .black, opponent: "Okafor", rating: 1655, clock: .correspondence(days: 3),
            san: san(queensGambitDeclined), mySeconds: 2 * 86_400 + 4 * 3600, theirSeconds: 2 * 86_400 + 8 * 3600,
            replies: ["e4", "Nxd5"], rated: true
        ),
        Seed(
            id: "dm4lindq", side: .white, opponent: "Lindqvist", rating: 1731, clock: .correspondence(days: 3),
            san: san(ruyLopez), mySeconds: 3 * 86_400 - 600, theirSeconds: 86_400 + 5 * 3600, replies: ["Nb8"]
        ),
        Seed(
            id: "dm5vasqu", side: .black, opponent: "Vasquez", rating: 1590, clock: .correspondence(days: 5),
            san: san(english), mySeconds: 4 * 86_400, theirSeconds: 3 * 86_400, replies: ["d4"]
        ),
        Seed(
            id: "dm6oriel", side: .white, opponent: "Oriel", rating: 1688, clock: .correspondence(days: 5),
            san: san(queensPawn), mySeconds: 5 * 86_400 - 7200, theirSeconds: 4 * 86_400, replies: ["Bb7"]
        ),
    ]

    /// Lichess's own classes: bullet under 3 minutes, blitz under 8, rapid under 25 and then classical.
    static func speed(_ clock: Clock) -> String {
        switch clock {
        case .correspondence: return "correspondence"
        case .realTime(let initial, let increment):
            let estimate = initial / 1000 + 40 * increment / 1000
            return estimate < 180 ? "bullet" : estimate < 480 ? "blitz" : estimate < 1500 ? "rapid" : "classical"
        }
    }

    static func san(_ line: String) -> [String] { line.split(separator: " ").map(String.init) }

    /// The challenge waiting when the event stream opens.
    static let challengeID = "dmchal01"

    struct FinishedSeed: Sendable {
        var id: String
        var side: Side
        var opponent: String?
        var aiLevel: Int?
        var rating: Int
        var speed: String
        var moves: String
        var status: String
        var winner: Side?
        var daysAgo: Int
    }

    static let finished: [FinishedSeed] = [
        FinishedSeed(
            id: "df01legl", side: .white, opponent: "Quillon", aiLevel: nil, rating: 1710, speed: "correspondence",
            moves: "e4 e5 Nf3 d6 Bc4 Bg4 Nc3 g6 Nxe5 Bxd1 Bxf7+ Ke7 Nd5#", status: "mate", winner: .white, daysAgo: 2
        ),
        FinishedSeed(
            id: "df02fool", side: .white, opponent: "Hale", aiLevel: nil, rating: 1544, speed: "rapid",
            moves: "f3 e5 g4 Qh4#", status: "mate", winner: .black, daysAgo: 4
        ),
        FinishedSeed(
            id: "df03oper", side: .white, opponent: "Tavish", aiLevel: nil, rating: 1620, speed: "correspondence",
            moves: "e4 e5 Nf3 d6 d4 Bg4 dxe5 Bxf3 Qxf3 dxe5 Bc4 Nf6 Qb3 Qe7 Nc3 c6 Bg5 b5 Nxb5 cxb5 Bxb5+ Nbd7 O-O-O Rd8 Rxd7 Rxd7 Rd1 Qe6 Bxd7+ Nxd7 Qb8+ Nxb8 Rd8#",
            status: "mate", winner: .white, daysAgo: 6
        ),
        FinishedSeed(
            id: "df04reti", side: .white, opponent: "Halloran", aiLevel: nil, rating: 1802, speed: "correspondence",
            moves: "e4 c6 d4 d5 Nc3 dxe4 Nxe4 Nf6 Qd3 e5 dxe5 Qa5+ Bd2 Qxe5 O-O-O Nxe4 Qd8+ Kxd8 Bg5+ Kc7 Bd8#",
            status: "mate", winner: .white, daysAgo: 9
        ),
        FinishedSeed(
            id: "df05ruyl", side: .black, opponent: "Sorensen", aiLevel: nil, rating: 1766, speed: "correspondence",
            moves: "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3 Nb8 d4 Nbd7 Nbd2 Bb7 Bc2 Re8 Nf1 Bf8 Ng3 g6 a4 c5 d5 c4",
            status: "resign", winner: .black, daysAgo: 12
        ),
        FinishedSeed(
            id: "df06draw", side: .white, opponent: "Pereira", aiLevel: nil, rating: 1698, speed: "classical",
            moves: "d4 Nf6 c4 e6 Nf3 d5 Nc3 Be7 Bf4 O-O e3 c5 dxc5 Bxc5 Qc2 Nc6 a3 Qa5",
            status: "draw", winner: nil, daysAgo: 15
        ),
        FinishedSeed(
            id: "df07time", side: .white, opponent: "Ambrose", aiLevel: nil, rating: 1675, speed: "correspondence",
            moves: "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6 Be2 e5 Nb3 Be7 O-O O-O Be3 Be6",
            status: "outoftime", winner: .white, daysAgo: 20
        ),
        FinishedSeed(
            id: "df08ital", side: .white, opponent: "Kessler", aiLevel: nil, rating: 1733, speed: "rapid",
            moves: "e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6 d3 d6 O-O O-O Bb3 a6 Re1 Ba7 Nbd2 Be6",
            status: "resign", winner: .white, daysAgo: 23
        ),
        FinishedSeed(
            id: "df09scho", side: .white, opponent: nil, aiLevel: 3, rating: 1500, speed: "rapid",
            moves: "e4 e5 Qh5 Nc6 Bc4 Nf6 Qxf7#", status: "mate", winner: .white, daysAgo: 27
        ),
        FinishedSeed(
            id: "df10abor", side: .black, opponent: "Fenwick", aiLevel: nil, rating: 1590, speed: "correspondence",
            moves: "e4", status: "aborted", winner: nil, daysAgo: 31
        ),
    ]
}
