import AppKit
import FairPlay
import Foundation
import Review
import Testing

@testable import BedfordApp

private let twoRows = """
    PuzzleId,FEN,Moves,Rating,RatingDeviation,Themes
    00008,r6k/pp2r2p/4Rp1Q/3p4/8/1N1P2R1/PqP2bPP/7K b - - 0 24,f2g3 e6e7 b2b1 b3c1 b1c1 h6c1,1819,77,crushing hangingPiece long middlegame
    0000H,r4rk1/pp3ppp/8/2bqp2b/3N4/P2Bn2P/1PPN1P2/R1BQ1RK1 w - - 1 15,d1h5 d5g2,1032,78,mate mateIn1 middlegame oneMove
    """

@MainActor
@Suite("Puzzles as their own place", .serialized)
struct RailPuzzlesTests {
    private func panel(_ model: AppModel, width: CGFloat = 218) -> RailPanel {
        let panel = RailPanel(model: model)
        panel.place(in: CGRect(x: 0, y: 0, width: width, height: 924))
        panel.layout()
        return panel
    }

    private func quiet() async -> Harness {
        let harness = Harness.make(populated: false)
        harness.model.puzzles.source = { PuzzleSet(text: twoRows) }
        await harness.model.start()
        return harness
    }

    private func sections(_ model: AppModel) -> [RailSection] { RailBuilder.sections(model, now: model.clock.now()) }

    // The switch

    // The lists

}
