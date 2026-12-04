import AppKit
import Foundation
import Rules

/// Where copied text goes and pasted text comes from. Tests and snapshots get their own, so the system
/// pasteboard is left alone.
public protocol TextBoard: Sendable {
    func write(_ text: String)
    func read() -> String?
}

public struct SystemTextBoard: TextBoard {
    public init() {}

    public func write(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    public func read() -> String? { NSPasteboard.general.string(forType: .string) }
}

public final class MemoryTextBoard: TextBoard, @unchecked Sendable {
    private let lock = NSLock()
    private var text: String?

    public init(_ text: String? = nil) { self.text = text }
    public func write(_ text: String) { lock.withLock { self.text = text } }
    public func read() -> String? { lock.withLock { text } }
}

public enum CopyKind: Sendable, Hashable {
    case pgn, fen
}

extension AppModel {
    nonisolated static let copyInProgressWords = "A game in progress cannot be copied. Copy it once it has ended and is open in Review."
    nonisolated static let copyEndedWords = "Open this game in Review, then copy it."
    nonisolated static let copyNothingWords = "Open a finished game in Review or Watch, then copy it."
    nonisolated static let pasteEmptyWords = "The pasteboard holds no game Bedford can read. Copy a PGN or a FEN, then paste again."
    nonisolated static let pasteFENWords = "This is not a position Bedford can read. Copy the whole FEN, then paste again."
    nonisolated static let pastedGameName = "pasted game"
    nonisolated static let pastedPositionID = "file:pasted position"

    /// Why Copy will not run now, or nil when it will. Copy works only on a game held under a viewing permit,
    /// so a position of a game in progress never reaches the pasteboard.
    public var copyRefusal: String? {
        if replaySession?.permit.isValid == true, replay != nil { return nil }
        if case .game = surface, let play { return play.result == nil ? Self.copyInProgressWords : Self.copyEndedWords }
        return Self.copyNothingWords
    }

    /// The text Copy would write, read from the record the permit was issued for. A copied PGN carries the
    /// moves and clocks and leaves out stored evaluations and comments, which the viewing permit does not cover.
    func copyText(_ kind: CopyKind) -> String? {
        guard copyRefusal == nil, let held = replaySession, let replay else { return nil }
        let record = held.permit.record
        switch kind {
        case .fen:
            return record.positions[min(max(replay.ply, 0), record.positions.count - 1)].fen
        case .pgn:
            let moves = record.moves.map { RecordedMove(move: $0.move, san: $0.san, clock: $0.clock) }
            guard let bare = try? GameRecord(tags: record.tags, start: record.start, moves: moves) else { return nil }
            return PGN.write([bare])
        }
    }

    func copy(_ kind: CopyKind) async {
        guard let text = copyText(kind) else { return }
        services.clipboard.write(text)
        replaySession?.announcement = kind == .pgn ? "Copied the PGN." : "Copied the FEN of this position."
        await refreshReplay()
    }

    /// Opens what the pasteboard holds through the same permit as a dropped file.
    @discardableResult
    public func openPasted() async -> ReplayOutcome {
        await openPasted(text: services.clipboard.read() ?? "")
    }

    /// A FEN opens as a position with no moves, and anything else is read as a PGN.
    @discardableResult
    public func openPasted(text: String) async -> ReplayOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return refusePaste(Self.pasteEmptyWords) }
        guard Self.looksLikeFEN(trimmed) else {
            let outcome = await openPGN(text: text, name: Self.pastedGameName)
            if case .refused(let words) = outcome, words == Self.unreadableWords { return refusePaste(Self.pasteEmptyWords) }
            return outcome
        }
        guard let position = Self.position(fromFEN: trimmed),
              let record = try? GameRecord(tags: [:], start: position, moves: [])
        else { return refusePaste(Self.pasteFENWords) }
        fileNotice = nil
        let outcome = await openReplay(id: Self.pastedPositionID, mode: .review, record: record, bottom: .white)
        switch outcome {
        case .refused(let words):
            fileNotice = words
        case .opened:
            if replaySession?.id == Self.pastedPositionID {
                replaySession?.announcement = "Opened the pasted position."
                await refreshReplay()
            }
        }
        return outcome
    }

    private func refusePaste(_ words: String) -> ReplayOutcome {
        fileNotice = words
        notice = words
        return .refused(words)
    }

    /// One line whose first field is eight ranks.
    nonisolated static func looksLikeFEN(_ text: String) -> Bool {
        guard !text.contains("\n"), !text.contains("["), let board = text.split(separator: " ").first else { return false }
        return board.split(separator: "/", omittingEmptySubsequences: false).count == 8
    }

    /// A FEN copied without its last fields is filled out with white to move and no rights.
    nonisolated static func position(fromFEN text: String) -> Position? {
        var fields = text.split(separator: " ").map(String.init)
        let rest = ["w", "-", "-", "0", "1"]
        if fields.count < 6 { fields += rest[(fields.count - 1)...] }
        guard let position = Position(fen: fields.prefix(6).joined(separator: " ")), !position.pieces.isEmpty else { return nil }
        return position
    }
}
