import Foundation
import Lichess
import Observation
import Rules

/// Holds the archive for the model: the rows the card reads, the store behind them and the one sync at a time.
/// With no store attached the archive is off, which is how every test that does not name it runs.
@MainActor @Observable
public final class ArchiveKeeper {
    public private(set) var rows: [ArchiveRow] = []
    @ObservationIgnored public var store: (any ArchiveStore)?
    @ObservationIgnored var contents = Archive()
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var again = false
    @ObservationIgnored var ended: Set<String> = []
    @ObservationIgnored var zone = TimeZone.current
    @ObservationIgnored private var account: String?

    public var isOn: Bool { store != nil }

    /// Reads the store once per account. The cursor comes from the games themselves, so a write cut short between its
    /// games and its state line cannot leave the two disagreeing.
    func open(_ store: any ArchiveStore, account name: String) async throws {
        guard account != name.lowercased() else { return }
        let record = try await store.load(account: name)
        var fresh = Archive()
        _ = fresh.add(record.games, me: name, zone: zone)
        fresh.state = record.state
        fresh.state.holdings.oldestCreatedAt = record.games.map(\.createdAt).min()
        fresh.state.holdings.newestCreatedAt = record.games.map(\.createdAt).max()
        contents = fresh
        account = name.lowercased()
        rows = contents.rows
    }

    func publish() { if rows != contents.rows { rows = contents.rows } }
}

extension AppModel {
    /// Starts a sync, or asks the running one to go round once more. Called after launch and when a game ends, and
    /// never by a timer.
    func startArchiveSync(ended id: String? = nil) {
        guard archive.isOn, canRead, !username.isEmpty else { return }
        if let id { archive.ended.insert(id) }
        guard archive.task == nil else {
            archive.again = true
            return
        }
        archive.task = Task { [weak self] in
            repeat {
                self?.archive.again = false
                await self?.syncArchive()
            } while self?.archive.again == true && !Task.isCancelled
            self?.archive.task = nil
        }
    }

    /// Each request waits its turn in the client's queue, and the next is planned only after the last is stored.
    /// A failure ends the run without a word. The next run picks up from what the store holds.
    func syncArchive() async {
        guard let store = archive.store, canRead, !username.isEmpty else { return }
        let account = username
        do {
            try await archive.open(store, account: account)
            let asked = archive.contents.state.watching.union(archive.ended)
                .subtracting(list.games.map(\.id)).filter { archive.contents.games[$0] == nil }
            archive.contents.state.watching.formUnion(list.games.map(\.id))
            var plan = ArchivePlan(holdings: archive.contents.state.holdings, ended: Set(asked))
            while let step = plan.next() {
                let (page, lines) = try await client.archivePageWithLines(step)
                guard username == account, !Task.isCancelled else { return }
                let fresh = archive.contents.add(page, me: account, zone: archive.zone)
                plan.took(step, page: page, fresh: fresh.count, lines: lines)
                archive.contents.state.holdings = plan.holdings
                if plan.next() == nil {
                    archive.contents.state.watching = Set(list.games.map(\.id)).union(plan.stillInProgress)
                    archive.ended.subtract(asked)
                }
                try await store.append(fresh, state: archive.contents.state, account: account)
                archive.publish()
            }
        } catch LichessError.unauthorized {
            await endSession(notice: Words.failure(LichessError.unauthorized))
        } catch {}
    }

    /// Opens a game from the archive in Review, through the same viewing permit as a row of the Finished group.
    @discardableResult
    public func openArchived(_ id: String) async -> ReplayOutcome {
        guard let game = archive.contents.games[id], let record = Self.record(from: game),
            let row = archive.contents.rows.first(where: { $0.id == id })
        else {
            let words = "This game could not be read, so it cannot be reviewed."
            notice = words
            return .refused(words)
        }
        return await openReplay(id: id, mode: .review, record: record, bottom: row.side == .white ? .white : .black)
    }
}
