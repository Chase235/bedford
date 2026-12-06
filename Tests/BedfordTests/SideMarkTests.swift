import AppKit
import Design
import Rules
import Testing

@testable import BedfordApp

/// Kevin, 6 December 2026, watching Spassky v Fischer: "How do you know which color is who?" Each player's row now
/// opens with a disc in that side's color, as Lichess marks its players, and the move count counts moves.
@MainActor
@Suite("Which side is which")
struct SideMarkTests {
    private func strip(_ side: Side) -> StripView {
        let view = StripView(frame: CGRect(x: 0, y: 0, width: 520, height: 32))
        view.apply(StripState(side: side, name: "Boris V Spassky", title: nil, rating: nil, taken: [], lead: 0, clock: nil, isToMove: false))
        return view
    }

    @Test("White's row opens with a light disc, and Black's with a dark one in a ring")
    func discs() {
        let white = strip(.white)
        let black = strip(.black)
        #expect(!white.sideMark.isHidden && !black.sideMark.isHidden)
        #expect(white.sideMark.backgroundColor == StripView.sideFill(.white).cgColor())
        #expect(black.sideMark.backgroundColor == StripView.sideFill(.black).cgColor())
        #expect(StripView.luminance(StripView.sideFill(.white)) > 0.7)
        #expect(StripView.luminance(StripView.sideFill(.black)) < 0.05)
        #expect(black.sideMark.borderWidth > 0)
    }

    @Test("The disc sits before the name, centered on its line")
    func placement() {
        let view = strip(.black)
        #expect(view.sideMark.frame.maxX < view.nameFrame.minX)
        #expect(abs(view.sideMark.frame.midY - view.nameFrame.midY) < 1)
    }

    @Test("A row that shows only the clock shows no disc, and VoiceOver hears the side")
    func clockOnlyAndSpoken() {
        let view = strip(.white)
        #expect((view.accessibilityLabel() ?? "").contains("White"))
        view.clockOnly = true
        #expect(view.sideMark.isHidden)
    }

    @Test("A move is a pair of half-moves: half-move 13 of 148 is move 7 of 74")
    func moveCount() {
        #expect(MoveCount.text(ply: 13, total: 148) == "Move 7 of 74")
        #expect(MoveCount.text(ply: 1, total: 6) == "Move 1 of 3")
        #expect(MoveCount.text(ply: 14, total: 15) == "Move 7 of 8")
    }
}
