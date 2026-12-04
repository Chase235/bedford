import Rules

/// One `info` line from a UCI engine that carries a score and a line of play.
struct EngineInfo: Sendable, Hashable {
    enum Raw: Sendable, Hashable {
        case centipawns(Int)
        case mate(Int)
    }

    var depth: Int
    var index: Int
    /// From the side to move, as engines write it.
    var raw: Raw
    var pv: [String]

    /// Nil for lines that carry no usable score: strings, current-move reports, and bounds that are not exact.
    init?(_ line: String) {
        let words = line.split(separator: " ").map(String.init)
        guard words.first == "info" else { return nil }
        var depth: Int?
        var index = 1
        var raw: Raw?
        var pv: [String] = []
        var i = 1
        while i < words.count {
            switch words[i] {
            case "string":
                return nil
            case "depth":
                depth = i + 1 < words.count ? Int(words[i + 1]) : nil
                i += 2
            case "multipv":
                index = i + 1 < words.count ? Int(words[i + 1]) ?? 1 : 1
                i += 2
            case "score":
                guard i + 2 < words.count, let value = Int(words[i + 2]) else { return nil }
                switch words[i + 1] {
                case "cp": raw = .centipawns(value)
                case "mate": raw = .mate(value)
                default: return nil
                }
                i += 3
                if i < words.count, words[i] == "lowerbound" || words[i] == "upperbound" { return nil }
            case "pv":
                pv = Array(words[(i + 1)...])
                i = words.count
            default:
                i += 1
            }
        }
        guard let depth, let raw, !pv.isEmpty else { return nil }
        self.depth = depth
        self.index = index
        self.raw = raw
        self.pv = pv
    }

    /// The score from White's side, given the side that was to move in the analysed position.
    func score(whenMoving side: Side) -> Score {
        let sign = side == .white ? 1 : -1
        switch raw {
        case .centipawns(let value): return .centipawns(value * sign)
        case .mate(let value): return .mate(value * sign)
        }
    }

    func line(from position: Position) -> EvaluationLine? {
        var current = position
        var moves: [Move] = []
        for text in pv {
            guard let move = UCI.normalize(text, in: current), let next = current.applying(move) else { break }
            moves.append(move)
            current = next
        }
        return moves.isEmpty ? nil : EvaluationLine(moves: moves, score: score(whenMoving: position.sideToMove))
    }
}
