import AppKit
import Board
import Foundation
import Game
import Rules

/// Plays the first bundled Watch game on this Mac through the calls a player's hand makes, and checks after every move
/// that the board, the record and the strips agree with the rules library. It shows no window.
@MainActor
enum SelfPlay {
    struct Disagreement: Error { var text: String }

    static func run() async -> Int32 {
        do {
            let report = try await play()
            print(report)
            return 0
        } catch let failure as Disagreement {
            print("Disagreement: " + failure.text)
            return 1
        } catch {
            print("Disagreement: \(error)")
            return 1
        }
    }

    private static func play() async throws -> String {
        let model = AppModel.makeDemo(settings: MemorySettings(), populated: false).model
        await model.start()
        guard let game = model.libraryGames?.games.first else { throw Disagreement(text: "The Watch library holds no game.") }
        guard await model.openLocalGame(), await Snapshot.settle({ model.play != nil }) else {
            throw Disagreement(text: "The game on this Mac did not open.")
        }
        let size = CGSize(width: 1512, height: 944)
        let stage = StageView(model: model, frame: CGRect(origin: .zero, size: size), settings: OverlaySettings(defaults: nil))
        stage.appearanceOverride = .graphite
        stage.scaleOverride = 2
        stage.reduceMotionOverride = true
        stage.boardView.drivesItself = false
        stage.boardView.soundMuted = true
        stage.boardView.reduceMotionOverride = true
        stage.schedule = { _, _ in {} }
        stage.layOut(in: CGRect(origin: .zero, size: size))
        try refresh(stage)

        var position = Position.start
        var played: [String] = []
        let promotes = game.record.moves.contains { $0.move.promotion != nil }
        for (index, recorded) in game.record.moves.enumerated() {
            let ply = index + 1
            let move = recorded.move
            guard position.legalMoves().contains(move) else { throw Disagreement(text: "Ply \(ply) is not legal in the rules library.") }
            let san = position.san(for: move)
            guard let next = position.applying(move) else { throw Disagreement(text: "Ply \(ply) does not apply.") }

            await model.place(move)
            if model.play?.actions.contains(where: { $0.kind == .send && $0.isEnabled }) == true { await model.sendPlaced() }
            guard await Snapshot.settle({ model.play?.plyCount == ply && model.play?.board.placedMove == nil }) else {
                throw Disagreement(text: "Ply \(ply) (\(san)) did not land in the model.")
            }
            played.append(san)
            position = next
            try refresh(stage)
            try check(ply: ply, san: san, move: move, position: position, played: played, stage: stage, model: model, promotes: promotes)
        }
        guard let result = model.play?.result else {
            throw Disagreement(text: "After \(played.count) moves the game has no result, and the record ends here.")
        }
        guard position.legalMoves().isEmpty else { throw Disagreement(text: "The model ended a game that still has legal moves.") }
        guard stage.statusLine.content.text == result.statusLine else {
            throw Disagreement(text: "The status line says \"\(stage.statusLine.content.text)\" and the model says \"\(result.statusLine)\".")
        }
        guard !stage.boardView.model.resultPlates.isEmpty else { throw Disagreement(text: "The board shows no result.") }
        return "Played \(played.count) moves of \(game.record.tags["White"] ?? "White") against \(game.record.tags["Black"] ?? "Black") "
            + "on this Mac, place then send. Every move agreed on the board, the record and the strips. "
            + "Result: \(result.statusLine) (the record says \(game.record.tags["Result"] ?? "none"))."
    }

    private static func refresh(_ stage: StageView) throws {
        stage.sync()
        stage.record.refresh()
        stage.boardView.advance(by: 2)
    }

    private static func check(
        ply: Int, san: String, move: Move, position: Position, played: [String], stage: StageView, model: AppModel,
        promotes: Bool
    ) throws {
        func fail(_ text: String) -> Disagreement { Disagreement(text: "Ply \(ply) (\(san)): " + text) }
        let board = stage.boardView.model
        guard board.position.key == position.key else { throw fail("the board shows a different position.") }
        guard board.lastMove == move else { throw fail("the board's last move is not this move.") }
        guard board.checkSquare == nil || position.isCheck else { throw fail("the board marks a check the rules do not.") }

        let rows = stage.record.list.rows
        let listed = rows.flatMap { [$0.white, $0.black] }.compactMap { $0 }
        guard listed == played else { throw fail("the record lists \(listed.suffix(2)) where the rules give \(played.suffix(2)).") }
        guard stage.record.list.currentPly == ply else { throw fail("the record marks ply \(stage.record.list.currentPly).") }

        guard let top = stage.topStrip.state, let bottom = stage.bottomStrip.state else { throw fail("a strip is empty.") }
        guard bottom.side == .white, top.side == .black else { throw fail("the strips are on the wrong sides.") }
        let result = model.play?.result
        for strip in [top, bottom] {
            let toMove = result == nil && position.sideToMove == strip.side
            guard strip.isToMove == toMove else { throw fail("the \(strip.side) strip has the wrong side to move.") }
            let lead = max(0, material(position, strip.side) - material(position, strip.side.opposite))
            guard strip.lead == lead else { throw fail("the \(strip.side) strip leads by \(strip.lead), the board by \(lead).") }
            if !promotes {
                let expected = missing(position, from: strip.side.opposite)
                guard strip.taken.map(\.rawValue).sorted() == expected.map(\.rawValue).sorted() else {
                    throw fail("the \(strip.side) strip holds the wrong taken pieces.")
                }
            }
        }
    }

    private static func value(_ kind: PieceKind) -> Int {
        switch kind {
        case .pawn: 1
        case .knight, .bishop: 3
        case .rook: 5
        case .queen: 9
        case .king: 0
        }
    }

    private static func material(_ position: Position, _ side: Side) -> Int {
        position.pieces.values.filter { $0.side == side }.reduce(0) { $0 + value($1.kind) }
    }

    /// The pieces `side` began with that are no longer on the board.
    private static func missing(_ position: Position, from side: Side) -> [PieceKind] {
        var counts: [PieceKind: Int] = [.pawn: 8, .knight: 2, .bishop: 2, .rook: 2, .queen: 1]
        for piece in position.pieces.values where piece.side == side { counts[piece.kind, default: 0] -= 1 }
        return counts.flatMap { kind, count in Array(repeating: kind, count: max(0, count)) }
    }
}
