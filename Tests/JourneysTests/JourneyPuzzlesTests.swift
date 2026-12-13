import Review
import Rules
import Testing

@testable import Journeys

struct JourneyPuzzlesTests {
    static let themes: Set = [
        "hangingPiece", "trappedPiece", "fork", "pin", "skewer", "discoveredAttack", "doubleCheck", "mateIn1", "mateIn2",
        "backRankMate", "smotheredMate", "anastasiaMate", "arabianMate", "hookMate", "cornerMate", "pawnEndgame",
        "promotion", "advancedPawn", "rookEndgame",
    ]

    @Test func everyRowReplaysAndCarriesAJourneyTheme() throws {
        let set = try JourneyPuzzles.bundled()
        #expect(set.entries.count == 14461)
        for entry in set.entries {
            #expect(throws: Never.self) { try set.puzzle(entry) }
            #expect(!Self.themes.isDisjoint(with: entry.themeList), "\(entry.id)")
            #expect((400...2399).contains(entry.rating))
        }
    }

    @Test func pickerFindsRareMatesAtEveryLevel() throws {
        let picker = PracticePicker(entries: try JourneyPuzzles.bundled().entries)
        for target in stride(from: 600.0, through: 2200, by: 200) {
            let found = try #require(picker.next(theme: "smotheredMate", target: target, seen: []))
            #expect(abs(Double(found.rating) - target) <= PracticePicker.window(around: target))
        }
    }
}
