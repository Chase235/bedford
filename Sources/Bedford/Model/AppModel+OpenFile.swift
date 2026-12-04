import Foundation
import Rules

extension AppModel {
    /// The largest file Bedford reads. A game is a few kilobytes, so more than this is a database.
    nonisolated public static let largestFile = 5 * 1024 * 1024

    /// Shows the file panel and opens what the player chose, through the same permit as any review.
    func chooseAndOpenFile() async {
        guard let url = await services.files.chooseFile() else { return }
        await openPGN(file: url)
    }

    /// Opens a PGN file in Review. A file dropped on the window and a file chosen in the panel both come here.
    @discardableResult
    public func openPGN(file url: URL) async -> ReplayOutcome {
        fileNotice = nil
        let read = await Task.detached { Self.read(url) }.value
        switch read {
        case .success(let text): return await openPGN(text: text, name: url.lastPathComponent)
        case .failure(let failure): return fail(failure.words)
        }
    }

    /// Opens the first game of `text` in Review. It goes through `openReplay` like a game of the player's own, so the
    /// list is read fresh and the lock's viewing permit decides.
    @discardableResult
    public func openPGN(text: String, name: String) async -> ReplayOutcome {
        fileNotice = nil
        guard text.utf8.count <= Self.largestFile else { return fail(Self.tooLargeWords) }
        let parsed = await Task.detached { Self.parse(text) }.value
        switch parsed {
        case .failure(let failure): return fail(failure.words)
        case .success(let found):
            let id = "file:" + name
            let outcome = await openReplay(id: id, mode: .review, record: found.record, bottom: .white)
            switch outcome {
            case .refused(let words):
                fileNotice = words
            case .opened:
                if found.count > 1, replaySession?.id == id {
                    replaySession?.announcement = "This file holds \(found.count) games. Bedford opened the first."
                    await refreshReplay()
                }
            }
            return outcome
        }
    }

    private func fail(_ words: String) -> ReplayOutcome {
        fileNotice = words
        notice = words
        return .refused(words)
    }

    // Reading, off the main actor

    nonisolated static let unreadableWords = "This file holds no game Bedford can read. Choose a file saved as PGN."
    nonisolated static let tooLargeWords = "This file is larger than 5 MB, so Bedford will not open it. Choose a file with one game in it."
    nonisolated static let missingWords = "Bedford could not read this file. Check that it is still there, then open it again."
    nonisolated static let variantWords = "This game is not standard chess, and Bedford opens standard chess only. Choose another file."

    nonisolated static func illegalWords(ply: Int) -> String {
        "Move \((ply + 1) / 2) in this file is not legal, so the game cannot be opened. Check the file, or choose another."
    }

    struct ReadFailure: Error, Sendable { var words: String }

    struct ParsedFile: Sendable {
        var record: GameRecord
        var count: Int
    }

    nonisolated private static func read(_ url: URL) -> Result<String, ReadFailure> {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if size > largestFile { return .failure(ReadFailure(words: tooLargeWords)) }
        guard let data = try? Data(contentsOf: url) else { return .failure(ReadFailure(words: missingWords)) }
        if data.count > largestFile { return .failure(ReadFailure(words: tooLargeWords)) }
        // Older PGN files are often Latin-1.
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return .failure(ReadFailure(words: unreadableWords))
        }
        return .success(text)
    }

    /// The first game, and how many the file holds. A bad game later in the file does not close the first.
    nonisolated static func parse(_ text: String) -> Result<ParsedFile, ReadFailure> {
        var games: [GameRecord]
        var count: Int
        do {
            games = try PGN.parse(text)
            count = games.count
        } catch {
            let parts = split(text)
            guard let first = parts.first else { return .failure(ReadFailure(words: unreadableWords)) }
            do {
                games = try PGN.parse(first)
                count = parts.count
            } catch {
                if let ply = illegalPly(in: error) { return .failure(ReadFailure(words: illegalWords(ply: ply))) }
                return .failure(ReadFailure(words: unreadableWords))
            }
        }
        guard var record = games.first, !record.moves.isEmpty else { return .failure(ReadFailure(words: unreadableWords)) }
        if let variant = record.tags["Variant"]?.lowercased(), !["standard", "chess", "?", ""].contains(variant) {
            return .failure(ReadFailure(words: variantWords))
        }
        // A "?" tag means unknown, and would otherwise be drawn as a name.
        let tags = record.tags.filter { $0.value != "?" && !$0.value.isEmpty }
        if tags.count != record.tags.count {
            guard let cleaned = try? GameRecord(tags: tags, start: record.start, moves: record.moves) else {
                return .failure(ReadFailure(words: unreadableWords))
            }
            record = cleaned
        }
        return .success(ParsedFile(record: record, count: count))
    }

    /// The reader reports a move that matches no legal move as a parse error that names its ply.
    nonisolated private static func illegalPly(in error: Error) -> Int? {
        switch error as? PGNError {
        case .illegalMove(let ply)?: return ply
        case .parse(let text)?:
            guard text.contains("SAN"), let found = text.range(of: #"ply (\d+)"#, options: .regularExpression) else { return nil }
            return Int(text[found].dropFirst(4))
        case nil: return nil
        }
    }

    /// Cuts a file into games at each Event tag that starts a line.
    nonisolated private static func split(_ text: String) -> [String] {
        var parts: [String] = []
        var current: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("[Event "), current.contains(where: { $0.hasPrefix("[Event ") }) {
                parts.append(current.joined(separator: "\n"))
                current = []
            }
            current.append(line)
        }
        parts.append(current.joined(separator: "\n"))
        return parts.filter { $0.contains("[") }
    }
}
