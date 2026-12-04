import Design
import Foundation

/// One line of a game's player room, already made plain.
public struct ChatEntry: Sendable, Hashable {
    public var name: String
    public var text: String
    public var isMine: Bool
    /// Lichess's own voice in the room: a draw offered, a takeback accepted.
    public var isSystem: Bool

    public var line: String { "\(name): \(text)" }
}

/// What the game stream last said about an opponent who left.
public struct OpponentAway: Sendable, Hashable {
    /// Seconds until a win can be claimed. Zero means now, and nil means the stream did not say.
    public var seconds: Int?
    /// The moves played when this was learned. A move since then means the opponent is back.
    var ply: Int
}

/// The words on the open game: its chat, the player's note and whether the opponent has left.
public struct WordsState: Sendable, Hashable {
    public var gameID: String?
    public var chatIsOn = true
    public var chat: [ChatEntry] = []
    /// Why the last line could not be said, until the next one is.
    public var chatNotice: String?
    public var note = ""
    public var away: OpponentAway?
}

/// The two quiet lines Moves' foot carries while they have something to say.
public struct FootWords: Sendable, Hashable {
    public var chat: String?
    public var note: String?

    public init(chat: String? = nil, note: String? = nil) {
        self.chat = chat
        self.note = note
    }

    var lines: [(text: String, color: ColorToken)] {
        [chat.map { ($0, ColorToken.textDim) }, note.map { ($0, ColorToken.textFaint) }].compactMap { $0 }
    }

    var spoken: String? {
        let parts = [chat.map { "Chat. \($0)" }, note.map { "Your note. \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}

enum WordsText {
    static let noteLimit = 2000
    static let chatKept = 200

    /// Chat is drawn as plain text and nothing else: control characters and line breaks become spaces.
    static func plain(_ text: String, limit: Int) -> String {
        let scalars = text.unicodeScalars.map { scalar -> Character in
            CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) ? " " : Character(scalar)
        }
        return String(String(scalars).trimmingCharacters(in: .whitespaces).prefix(limit))
    }

    static func firstLine(_ note: String) -> String? {
        let line = note.split(whereSeparator: \.isNewline).first.map { plain(String($0), limit: 140) } ?? ""
        return line.isEmpty ? nil : line
    }

    static func seconds(_ count: Int) -> String { count == 1 ? "1 second" : "\(count) seconds" }

    static func away(name: String, seconds: Int?, canClaim: Bool) -> String {
        guard let seconds else { return "\(name) left the game." }
        if seconds > 0 { return "\(name) left. A win can be claimed in \(Self.seconds(seconds))." }
        return canClaim ? "\(name) left. Claim a win or a draw, or wait." : "\(name) left the game."
    }
}

/// The player's notes, one for each game. They stay on this Mac.
public protocol NoteStore: Sendable {
    func note(for gameID: String) -> String
    /// An empty text removes the note.
    func setNote(_ text: String, for gameID: String)
}

public final class MemoryNotes: NoteStore, @unchecked Sendable {
    private let lock = NSLock()
    private var notes: [String: String]

    public init(_ notes: [String: String] = [:]) { self.notes = notes }

    public func note(for gameID: String) -> String { lock.withLock { notes[gameID] ?? "" } }
    public func setNote(_ text: String, for gameID: String) {
        lock.withLock { notes[gameID] = text.isEmpty ? nil : text }
    }
}

/// One JSON file in Application Support, read on first use and written whole on every change.
public final class FileNotes: NoteStore, @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private var notes: [String: String]?

    public init(file: URL = FileNotes.standardFile) { self.file = file }

    public static var standardFile: URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())).appendingPathComponent("Bedford/notes.json")
    }

    private func loaded() -> [String: String] {
        if let notes { return notes }
        let read = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        notes = read
        return read
    }

    public func note(for gameID: String) -> String { lock.withLock { loaded()[gameID] ?? "" } }

    public func setNote(_ text: String, for gameID: String) {
        lock.withLock {
            var all = loaded()
            all[gameID] = text.isEmpty ? nil : text
            notes = all
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(all) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
