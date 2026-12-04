import Foundation
import Lichess

public struct ArchiveRecord: Sendable, Hashable {
    public var games: [FinishedGame] = []
    public var state = ArchiveState()
}

/// Where the archive is kept between launches. Games are only ever added.
public protocol ArchiveStore: Sendable {
    func load(account: String) async throws -> ArchiveRecord
    func append(_ games: [FinishedGame], state: ArchiveState, account: String) async throws
}

/// The demo's store, and the tests'. Nothing reaches the disk.
public final class MemoryArchiveStore: ArchiveStore, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: ArchiveRecord] = [:]
    private var writes = 0

    public init() {}

    public var appendCount: Int { lock.withLock { writes } }

    public func load(account: String) async throws -> ArchiveRecord {
        lock.withLock { records[account.lowercased()] ?? ArchiveRecord() }
    }

    public func append(_ games: [FinishedGame], state: ArchiveState, account: String) async throws {
        lock.withLock {
            var record = records[account.lowercased()] ?? ArchiveRecord()
            record.games += games
            record.state = state
            records[account.lowercased()] = record
            writes += 1
        }
    }
}

/// One ndjson file per account. Each append writes its games and then the state they leave, in one write, so the
/// last state line a reader finds never claims a game the file lacks.
public actor ArchiveFile: ArchiveStore {
    private struct StateLine: Codable { var archive: ArchiveState }

    private let folder: URL

    public init(folder: URL) { self.folder = folder }

    public static func inApplicationSupport() -> ArchiveFile {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return ArchiveFile(folder: support.appendingPathComponent("Bedford/Archive"))
    }

    func url(account: String) -> URL {
        let safe = account.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        return folder.appendingPathComponent("\(safe.isEmpty ? "account" : safe).ndjson")
    }

    /// A line that cannot be read is passed over: a write cut short by a quit leaves one at the end of the file.
    public func load(account: String) async throws -> ArchiveRecord {
        guard let data = try? Data(contentsOf: url(account: account)) else { return ArchiveRecord() }
        let decoder = JSONDecoder()
        var record = ArchiveRecord()
        var seen: Set<String> = []
        for line in data.split(separator: 0x0A) {
            if let state = try? decoder.decode(StateLine.self, from: Data(line)) {
                record.state = state.archive
            } else if let game = try? decoder.decode(FinishedGame.self, from: Data(line)), seen.insert(game.id).inserted {
                record.games.append(game)
            }
        }
        return record
    }

    public func append(_ games: [FinishedGame], state: ArchiveState, account: String) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var chunk = Data([0x0A])
        for game in games { chunk += try encoder.encode(game) + [0x0A] }
        chunk += try encoder.encode(StateLine(archive: state)) + [0x0A]
        let url = url(account: account)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: chunk)
    }
}
