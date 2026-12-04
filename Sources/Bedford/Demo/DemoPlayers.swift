import Foundation

/// The recorded public data of the demo's players, in the shapes of GET /api/user, /api/users/status and
/// /api/crosstable. Every number comes from the player's name, so a card reads the same each time.
enum DemoPlayers {
    /// The rating each player has in the demo's lists, by lowercase name.
    private static let ratings: [String: Int] = {
        var found: [String: Int] = ["maren": 1788]
        for seed in DemoData.games { found[seed.opponent.lowercased()] = seed.rating }
        for seed in DemoData.finished { if let name = seed.opponent { found[name.lowercased()] = seed.rating } }
        return found
    }()

    private static let titled: [String: String] = ["marit": "CM", "halloran": "FM"]

    private static func seed(_ id: String) -> Int { id.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 9973 } }

    private static func display(_ id: String) -> String { id.prefix(1).uppercased() + id.dropFirst() }

    static func user(_ name: String) -> Data? {
        let id = name.lowercased()
        guard let rating = ratings[id] else { return nil }
        let n = seed(id)
        func perf(_ offset: Int, games: Int) -> [String: Any] {
            ["games": games, "rating": rating + offset, "rd": 45 + n % 40, "prog": n % 30 - 15]
        }
        var body: [String: Any] = [
            "id": id, "username": display(id), "url": "https://lichess.org/@/\(display(id))",
            "perfs": [
                "blitz": perf(-64 + n % 50, games: 200 + n % 900), "rapid": perf(-30 + n % 60, games: 80 + n % 400),
                "classical": perf(-20 + n % 40, games: 20 + n % 90), "correspondence": perf(0, games: 40 + n % 260),
            ],
            "createdAt": DemoData.anchor - Int64(400 + n % 2600) * 86_400_000,
            "seenAt": DemoData.anchor - Int64(n % 5000) * 1000,
            "count": [
                "all": 600 + n % 4000, "rated": 400 + n % 3000, "win": 300 + n % 1500, "loss": 200 + n % 1400,
                "draw": 40 + n % 300, "bookmark": 0, "playing": 1 + n % 6, "import": 0, "me": n % 4,
            ],
        ]
        if let title = titled[id] { body["title"] = title }
        return encode(body)
    }

    static func status(ids: String) -> Data {
        let rows: [[String: Any]] = ids.split(separator: ",").map { $0.lowercased() }.filter { ratings[$0] != nil }.map { id in
            var row: [String: Any] = ["id": id, "name": display(id)]
            if let title = titled[id] { row["title"] = title }
            if seed(id) % 2 == 0 || id == "maren" { row["online"] = true }
            return row
        }
        return encode(rows)
    }

    /// The score of two players over the games between them. A player the demo does not know has none.
    static func crosstable(_ first: String, _ second: String) -> Data {
        let a = first.lowercased(), b = second.lowercased()
        let other = a == DemoData.me ? b : a
        guard ratings[other] != nil else { return encode(["users": [a: 0, b: 0], "nbGames": 0]) }
        let n = seed(other)
        let games = n % 4
        let mine = Double((n / 4) % (games * 2 + 1)) / 2
        let score: (String) -> Double = { $0 == other ? Double(games) - mine : mine }
        return encode(["users": [a: score(a), b: score(b)], "nbGames": games])
    }

    private static func encode(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}
