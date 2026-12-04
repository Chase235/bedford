import FairPlay
import Foundation
import Lichess
import Review
import Rules
import Telemetry

extension AppModel {
    /// The form with the last settings used. Rated always starts as casual.
    public func makeNewGameForm() -> NewGameForm {
        var form = services.settings.loadForm() ?? NewGameForm()
        form.rated = false
        return form
    }

    /// Checks the form before the server is asked, and starts the game. A refusal is in words and nothing was sent.
    public func startNewGame(_ form: NewGameForm, confirmingSeekLimit confirmed: Bool = false) async -> NewGameOutcome {
        if form.kind.needsLichess {
            guard isSignedIn else {
                return .refused("Sign in with Lichess to start a game there. A game on this Mac needs no account.")
            }
            if let words = form.refusal(gamesInProgress: max(list.count, playingCountHint)) { return .refused(words) }
            if !confirmed, form.kind == .correspondence || form.kind == .realTime,
               let warning = await client.seekNotice() {
                return .needsConfirmation(warning)
            }
        } else if let words = form.refusal(gamesInProgress: 0) {
            return .refused(words)
        }

        var saved = form
        saved.rated = false
        do {
            switch form.kind {
            case .onThisMac:
                let side: Side = form.color == .random ? services.coin() : (form.color == .white ? .white : .black)
                await openLocalGame(side: side, start: form.startPosition ?? .start)
            case .correspondence:
                let receipt = try await client.seekCorrespondence(days: form.days, rated: form.rated, color: form.color.wire)
                list.addSeek(seekRow(id: receipt.id, form: form, realTime: false))
            case .realTime:
                startRealTimeSeek(form)
            case .namedPlayer:
                let challenge = try await client.challenge(user: form.username.trimmingCharacters(in: .whitespaces), form.request)
                list.challengeArrived(outgoingRow(challenge))
            case .ai:
                try await client.challengeAI(level: form.aiLevel, form.request)
            case .engine:
                let side: Side = form.color == .random ? services.coin() : (form.color == .white ? .white : .black)
                if let words = await openEngineGame(level: form.aiLevel, side: side) { return .refused(words) }
            }
        } catch {
            return .failed(Words.failure(error))
        }
        services.settings.saveForm(saved)
        Telemetry.capture(.gameStarted(kind: Self.telemetryKind(form)))
        return .started
    }

    private static func telemetryKind(_ form: NewGameForm) -> Telemetry.GameKind {
        switch form.kind {
        case .correspondence: .lichessCorrespondence
        case .realTime: .lichessRealtime
        case .namedPlayer: form.effectiveTime == .correspondence ? .lichessCorrespondence : .lichessRealtime
        case .ai: .lichessAI
        case .onThisMac: .passAndPlay
        case .engine: .bot
        }
    }

    private func seekRow(id: String, form: NewGameForm, realTime: Bool) -> GameRow {
        let time = realTime ? Self.clockText(minutes: form.minutes, increment: form.increment) : Self.daysText(form.days)
        return GameRow(
            id: id, kind: .seek, group: .seeking, mark: .smallDot, opponent: "Anyone", opponentRating: nil,
            words: "seeking · " + time + " · " + (form.rated ? "rated" : "casual"), deadline: nil, isRealTime: realTime,
            position: nil, lastMove: nil, side: .white, isYourMove: false, isPlayable: true, isEnded: false
        )
    }

    private func outgoingRow(_ challenge: Challenge) -> GameRow {
        let time: String
        switch challenge.timeControl {
        case .clock(_, _, let show): time = show
        case .correspondence(let days): time = Self.daysText(days)
        case .unlimited: time = "no clock"
        }
        return GameRow(
            id: challenge.id, kind: .seek, group: .seeking, mark: .smallDot,
            opponent: challenge.destUser?.name ?? "Opponent", opponentRating: challenge.destUser?.rating,
            words: "waiting for an answer · " + time, deadline: nil, isRealTime: challenge.speed != "correspondence",
            position: nil, lastMove: nil, side: .white, isYourMove: false, isPlayable: true, isEnded: false
        )
    }

    private func startRealTimeSeek(_ form: NewGameForm) {
        let id = "seek-\(UUID().uuidString.prefix(8).lowercased())"
        list.addSeek(seekRow(id: id, form: form, realTime: true))
        let client = self.client
        seekTasks[id] = Task { [weak self] in
            do {
                let stream = await client.seekRealTime(
                    minutes: form.minutes, increment: form.increment, rated: form.rated, color: form.color.wire
                )
                for try await _ in stream {}
                self?.seekEnded(id, failure: nil)
            } catch {
                self?.seekEnded(id, failure: Words.failure(error))
            }
        }
    }

    private func seekEnded(_ id: String, failure: String?) {
        seekTasks[id] = nil
        if list.row(id) != nil { list.remove(id: id) }
        if let failure { notice = failure }
    }

    static func clockText(minutes: Double, increment: Int) -> String {
        let whole = minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
        return "\(whole)+\(increment)"
    }

    static func daysText(_ days: Int) -> String { days == 1 ? "1 day per move" : "\(days) days per move" }
}
