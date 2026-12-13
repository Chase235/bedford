/// The English name Lichess shows for each puzzle theme (lila translation/source/puzzleTheme.xml),
/// so a name in Bedford matches the one on Lichess. Tags that describe length, source or score are left out.
public enum ThemeNames {
    static let names: [String: String] = [
        "advancedPawn": "Advanced pawn",
        "anastasiaMate": "Anastasia's mate",
        "arabianMate": "Arabian mate",
        "attackingF2F7": "Attacking f2 or f7",
        "attraction": "Attraction",
        "backRankMate": "Back rank mate",
        "balestraMate": "Balestra mate",
        "blindSwineMate": "Blind Swine mate",
        "bishopEndgame": "Bishop endgame",
        "bodenMate": "Boden's mate",
        "castling": "Castling",
        "capturingDefender": "Capture the defender",
        "collinearMove": "Collinear move",
        "cornerMate": "Corner mate",
        "discoveredCheck": "Discovered check",
        "doubleBishopMate": "Double bishop mate",
        "dovetailMate": "Dovetail mate",
        "kingsideAttack": "Kingside attack",
        "clearance": "Clearance",
        "defensiveMove": "Defensive move",
        "deflection": "Deflection",
        "discoveredAttack": "Discovered attack",
        "doubleCheck": "Double check",
        "endgame": "Endgame",
        "enPassant": "En passant",
        "epauletteMate": "Epaulette mate",
        "exposedKing": "Exposed king",
        "fork": "Fork",
        "hangingPiece": "Hanging piece",
        "hookMate": "Hook mate",
        "interference": "Interference",
        "intermezzo": "Intermezzo",
        "killBoxMate": "Kill box mate",
        "pillsburysMate": "Pillsbury's mate",
        "morphysMate": "Morphy's mate",
        "swallowstailMate": "Swallow's tail mate",
        "triangleMate": "Triangle mate",
        "vukovicMate": "Vuković mate",
        "knightEndgame": "Knight endgame",
        "mate": "Checkmate",
        "mateIn1": "Mate in 1",
        "mateIn2": "Mate in 2",
        "mateIn3": "Mate in 3",
        "mateIn4": "Mate in 4",
        "mateIn5": "Mate in 5 or more",
        "middlegame": "Middlegame",
        "opening": "Opening",
        "operaMate": "Opera mate",
        "pawnEndgame": "Pawn endgame",
        "pin": "Pin",
        "promotion": "Promotion",
        "queenEndgame": "Queen endgame",
        "queenRookEndgame": "Queen and Rook",
        "queensideAttack": "Queenside attack",
        "quietMove": "Quiet move",
        "rookEndgame": "Rook endgame",
        "sacrifice": "Sacrifice",
        "skewer": "Skewer",
        "smotheredMate": "Smothered mate",
        "trappedPiece": "Trapped piece",
        "underPromotion": "Underpromotion",
        "xRayAttack": "X-Ray attack",
        "zugzwang": "Zugzwang",
    ]

    /// Names that open on a person's or a game's name keep their capital inside a sentence.
    static let proper = ["Anastasia", "Arabian", "Balestra", "Blind Swine", "Boden", "Morphy", "Opera", "Pillsbury", "Vuković"]

    /// The name as Lichess shows it, or nil for a tag that is not an idea.
    public static func title(_ theme: String) -> String? { names[theme] }

    /// The name inside a sentence: "back rank mate", "Anastasia's mate".
    public static func inSentence(_ theme: String) -> String? {
        guard let name = names[theme] else { return nil }
        if proper.contains(where: name.hasPrefix) { return name }
        return name.prefix(1).lowercased() + name.dropFirst()
    }
}
