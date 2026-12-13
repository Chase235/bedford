import Rules

/// The fact sentences Chase approved on 2026-12-12 (fork and undefended reworded in the playful pass), worded from a claim. Every word that names
/// a piece, a square or a move comes from the fact sheet.
extension FactSheet {
    public func sentence(_ claim: Claim) -> String? {
        switch claim {
        case .captures(let p): "\(san) takes the \(p.kind.rawValue) on \(p.square.name)."
        case .check: "\(san) is check."
        case .mate: "\(san) is mate."
        case .fork(let a, let t): "The \(a.kind.rawValue) on \(a.square.name) hits \(Self.targets(t))."
        case .pin(let a, let b, let c):
            "The \(a.kind.rawValue) on \(a.square.name) pins the \(b.kind.rawValue) on \(b.square.name) to the \(c.kind.rawValue) behind it."
        case .undefended(let p): "The \(p.kind.rawValue) on \(p.square.name) is under attack, and nobody is guarding it."
        case .theme(let key): ThemeNames.inSentence(key).map { "This is \(Self.article($0))\($0)." }
        }
    }

    /// King first, then by value. Loose pawns drop out when two pieces remain; two of a kind read "both rooks".
    static func targets(_ pieces: [PieceAt]) -> String {
        let named = pieces.filter { $0.kind != .pawn }
        let kinds = (named.count >= 2 ? named : pieces).map(\.kind)
            .sorted { PieceKind.allCases.firstIndex(of: $0)! < PieceKind.allCases.firstIndex(of: $1)! }
        var phrases: [String] = []
        for kind in kinds where !phrases.contains(where: { $0.hasSuffix(kind.rawValue) || $0.hasSuffix(kind.rawValue + "s") }) {
            phrases.append(kinds.filter { $0 == kind }.count > 1 ? "both \(kind.rawValue)s" : "the \(kind.rawValue)")
        }
        return list(phrases)
    }

    static func list(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    /// "a fork", "an x-ray attack", and no article before a possessive name such as "Anastasia's mate".
    static func article(_ name: String) -> String {
        if name.split(separator: " ").first?.hasSuffix("'s") == true { return "" }
        let first = name.lowercased().first ?? "b"
        return "aeiou".contains(first) || name.lowercased().hasPrefix("x-") ? "an " : "a "
    }
}
