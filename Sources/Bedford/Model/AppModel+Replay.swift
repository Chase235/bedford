import Board
import FairPlay
import Foundation
import Game
import Lichess
import Review
import Rules

public enum ReplayOutcome: Sendable, Hashable {
    case opened
    case refused(String)
}

struct ReplaySession {
    var id: String
    var mode: ReplayMode
    var record: GameRecord
    var permit: ViewingPermit
    var player: PGNPlayer
    var title: String
    var detail: String
    var hasClocks: Bool
    var bottom: Side
    var speed = PaceScale.defaultPosition
    var isPlaying = false
    var generation = 0
    var announcement: String?
    var evaluation: Evaluation?
    var evaluationLine: String?
    var isEvaluating = false
    var evaluationPermit: EvaluationPermit?
    var evaluationTask: Task<Void, Never>?
    var playTask: Task<Void, Never>?
    var clockBasis: Duration?
    var depth = ReviewDepthSession()
}

extension AppModel {
    // The library

    public func loadLibrary() async {
        do {
            let games = try await services.library()
            libraryGames = games
            library = await Library.sharedRows(games)
            await loadShelf()
            await refreshLibraryAccess()
        } catch {
            libraryGames = nil
            library = []
            notice = "The library of games could not be read."
        }
    }

    // Opening

    /// Opens a finished game in Review, through the lock's viewing permit. Refused with a reason in words when the lock is closed.
    @discardableResult
    public func openReview(of id: String) async -> ReplayOutcome {
        if list.finished[id] == nil, list.row(id)?.isEnded == true { await readFinished() }
        guard let made = reviewRecord(for: id) else {
            return .refused("This game could not be read, so it cannot be reviewed. \(Words.readStep.capitalizedFirst), then try again.")
        }
        return await openReplay(id: id, mode: .review, record: made.record, bottom: made.bottom)
    }

    /// Opens a library game in Watch, through the lock's viewing permit.
    @discardableResult
    public func openWatch(id: String) async -> ReplayOutcome {
        guard let game = libraryGames?.games.first(where: { $0.id == id }) else {
            return await openKept(id: id)
        }
        return await openReplay(id: id, mode: .watch, record: game.record, bottom: .white)
    }

    private func refuse(_ refusal: Refusal, id: String, subject: String) -> ReplayOutcome {
        let words = Words.refusal(refusal, closing: subject)
        notice = words
        if open?.id == id, snapshot?.result != nil {
            reviewNotice = words
            rebuildPlay()
        }
        return .refused(words)
    }

    /// The list is read fresh before the first permit, and the permit is checked again after every await that
    /// follows it, so a game that starts on the way in closes the door instead of opening it on a dead permit.
    func openReplay(id: String, mode: ReplayMode, record: GameRecord, bottom: Side) async -> ReplayOutcome {
        let subject = mode == .review ? "Review" : "Watch"
        if asksBeforeLeaving({ [self] in _ = await openReplay(id: id, mode: mode, record: record, bottom: bottom) }) {
            return .refused(AskWords.leave)
        }
        await readListAndWait(.permit)
        if case .failure(let refusal) = await lock.viewingPermit(for: record, at: clock.now()) {
            return refuse(refusal, id: id, subject: subject)
        }
        openGeneration += 1
        let mine = openGeneration
        let swap = await swapBoard()
        defer { swap.end() }
        guard mine == openGeneration else { return .opened }
        for _ in 0..<3 {
            switch await lock.viewingPermit(for: record, at: clock.now()) {
            case .failure(let refusal):
                return refuse(refusal, id: id, subject: subject)
            case .success(let permit):
                let player = PGNPlayer(permit: permit, lock: lock)
                if mode == .review { _ = await player.move(toPly: record.moves.count) }
                if let hook = afterPermitIssued {
                    afterPermitIssued = nil
                    await hook()
                }
                guard permit.isValid else { continue }
                let hasClocks = record.moves.contains { $0.clock != nil }
                replaySession = ReplaySession(
                    id: id, mode: mode, record: record, permit: permit, player: player, title: Library.names(record),
                    detail: Library.detail(record), hasClocks: hasClocks, bottom: bottom,
                    announcement: mode == .review ? "Review. Left and Right step through the game." : nil
                )
                surface = mode == .review ? .review(id) : .watch(id)
                armPermitDeadline()
                await refreshReplay()
                return .opened
            }
        }
        let words = "Your games changed while \(subject.lowercased()) was opening. Try again."
        notice = words
        return .refused(words)
    }

    private func reviewRecord(for id: String) -> (record: GameRecord, bottom: Side)? {
        if open?.id == id, let snap = snapshot, snap.result != nil {
            return Self.record(from: snap).map { ($0, snap.playerSide) }
        }
        if let game = list.finished[id], let row = list.row(id) {
            return Self.record(from: game).map { ($0, row.side) }
        }
        return nil
    }

    static func record(from snapshot: GameSnapshot) -> GameRecord? {
        let moves = snapshot.moves.indices.map { index in
            RecordedMove(move: snapshot.moves[index], san: snapshot.positions[index].san(for: snapshot.moves[index]))
        }
        var tags = [
            "White": snapshot.players[.white]?.name ?? "White", "Black": snapshot.players[.black]?.name ?? "Black",
        ]
        if let rating = snapshot.players[.white]?.rating { tags["WhiteElo"] = String(rating) }
        if let rating = snapshot.players[.black]?.rating { tags["BlackElo"] = String(rating) }
        if let result = snapshot.result { tags["Result"] = pgnResult(result) }
        return try? GameRecord(tags: tags, start: snapshot.positions[0], moves: moves)
    }

    static func record(from game: FinishedGame) -> GameRecord? {
        guard game.variant == "standard" else { return nil }
        var moves: [RecordedMove] = []
        let tokens = (game.moves ?? "").split(separator: " ").map(String.init)
        guard let replayed = FinishedMoves.moves(of: game.moves ?? "") else { return nil }
        for (index, token) in tokens.enumerated() {
            let clock = game.clocks.flatMap { index < $0.count ? Duration.milliseconds($0[index] * 10) : nil }
            moves.append(RecordedMove(move: replayed[index], san: token, clock: clock))
        }
        func name(_ player: FinishedPlayer, _ fallback: String) -> String {
            player.user?.name ?? player.aiLevel.map { "Lichess AI level \($0)" } ?? fallback
        }
        var tags = ["White": name(game.players.white, "White"), "Black": name(game.players.black, "Black")]
        if let rating = game.players.white.rating { tags["WhiteElo"] = String(rating) }
        if let rating = game.players.black.rating { tags["BlackElo"] = String(rating) }
        tags["Result"] = game.winner == .white ? "1-0" : game.winner == .black ? "0-1" : "1/2-1/2"
        tags["Date"] = date(ms: game.createdAt)
        return try? GameRecord(tags: tags, start: .start, moves: moves)
    }

    private static func date(ms: Int64) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents(
            in: TimeZone(identifier: "UTC") ?? .current, from: Date(timeIntervalSince1970: Double(ms) / 1000)
        )
        return String(format: "%04d.%02d.%02d", components.year ?? 0, components.month ?? 1, components.day ?? 1)
    }

    private static func pgnResult(_ result: GameResult) -> String {
        switch result.outcome {
        case .win(let side): side == .white ? "1-0" : "0-1"
        case .draw: "1/2-1/2"
        case .aborted: "*"
        }
    }

    // Closing, and what a permit ending withdraws

    /// Ends Review or Watch. What it showed is withdrawn at once, and `announcing` says why when the lock ended it.
    func closeReplay(announcing words: String?) {
        guard let held = replaySession else { return }
        held.evaluationTask?.cancel()
        held.depth.task?.cancel()
        held.playTask?.cancel()
        permitDeadlineTask?.cancel()
        permitDeadlineTask = nil
        evaluateAgainAfterRead = false
        replaySession = nil
        replay = nil
        switch surface {
        case .review, .watch: surface = .overview
        default: break
        }
        if let words { notice = words }
        Task { await held.player.pause() }
    }

    public func closeReplayView() { closeReplay(announcing: nil) }

    /// Called after every change of the lock's knowledge. An evaluation goes the moment its permit ends, and a
    /// viewing permit is asked for again, so a game that opens elsewhere closes Review and Watch at once.
    func withdrawEndedPermits() async {
        await withdrawEndedAnalysis()
        if var held = replaySession, let permit = held.evaluationPermit, !permit.isValid {
            if permit.deadline.map({ $0 <= clock.now() }) ?? false { evaluateAgainAfterRead = true }
            held.evaluationTask?.cancel()
            held.evaluation = nil
            held.isEvaluating = false
            held.evaluationPermit = nil
            held.evaluationLine = Words.evaluationWithdrawn(listIsOld: listStatus.isStale(at: clock.now()))
            replaySession = held
            await refreshReplay()
        }
        await refreshLibraryAccess()
        if let held = replaySession, !held.permit.isValid { _ = await renewReplayPermit() }
        armPermitDeadline()
        if evaluateAgainAfterRead, replaySession != nil, !isReading {
            evaluateAgainAfterRead = false
            await requestEvaluation()
        }
    }

    /// Reads the list when the lock would call it stale. Every path that asks the lock for a permit goes through this,
    /// so a permit is never refused for the age of a list that was only waiting for its timer. It waits for a read
    /// in flight, except from inside that read, which would wait on itself.
    func refreshListIfStale() async {
        guard canRead, !Self.inReadChain else { return }
        if isReading { await withCheckedContinuation { readWaiters.append($0) } }
        guard listStatus.isStale(at: clock.now()) else { return }
        await readListAndWait(.permit)
    }

    /// Asks the lock whether any library game would open now, so the overview can leave its tiles undrawn when not.
    func refreshLibraryAccess() async {
        let sample = libraryGames?.games.first?.record
            ?? (try? GameRecord(tags: [:], start: .start, moves: []))
        guard let sample else { return }
        var refusal: Refusal?
        if case .failure(let why) = await lock.viewingPermit(for: sample, at: clock.now()) { refusal = why }
        if refusal != libraryRefusal { libraryRefusal = refusal }
    }

    /// How long before the list turns old it is read again while a game is open in Review or Watch.
    static let renewalLead = Duration.seconds(20)

    /// One wake for the list's age, and none when the list timer already keeps the list fresh.
    /// With a game open in Review or Watch it comes shortly before the list turns five minutes old: the list is read
    /// and a new permit taken while the old one still stands, so the board never blanks. With nothing open and the
    /// window hidden the timer is off, so the wake comes at the end, reads nothing, and only withdraws what an old
    /// list no longer allows.
    func armPermitDeadline() {
        func disarm() {
            permitDeadlineTask?.cancel()
            permitDeadlineTask = nil
            permitWakeAt = nil
        }
        guard canRead, let read = listStatus.lastRead else { return disarm() }
        let stale = read + ListStatus.staleAfter
        let now = clock.now()
        var wake = stale + .milliseconds(1)
        if replaySession != nil {
            let early = stale - Self.renewalLead
            if early > now {
                wake = early
            } else if listStatus.failure == nil, !isReading {
                renewAfterRead()
                return
            }
            // An evaluation keeps the deadline of the list it was asked under, and must go at that instant.
            if let end = replaySession?.evaluationPermit?.deadline, end > now { wake = min(wake, end + .milliseconds(1)) }
        } else if windowIsVisible {
            return disarm()
        }
        guard wake > now else { return disarm() }
        // Every change of the lock comes through here, and a wake already set for the same instant is left alone.
        if permitDeadlineTask != nil, permitWakeAt == wake { return }
        permitDeadlineTask?.cancel()
        permitWakeAt = wake
        let clock = self.clock
        let wait = now.duration(to: wake)
        permitDeadlineTask = Self.apart { [weak self] in
            do { try await clock.sleep(wait) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.permitDeadlineTask = nil
            self.permitWakeAt = nil
            self.renewAfterRead()
        }
    }

    /// Apart from the task that slept, because every read re-arms the wake and a cancelled request would fail the read.
    private func renewAfterRead() {
        _ = Self.apart { [weak self] in
            guard let self else { return }
            // Only an open game is worth a read here, and a wake for an evaluation's end finds the list fresh.
            if self.replaySession != nil,
                self.listStatus.lastRead.map({ self.clock.now() >= $0 + ListStatus.staleAfter - Self.renewalLead }) ?? true
            {
                await self.readListAndWait(.permit)
            }
            if let held = self.replaySession, let read = self.listStatus.lastRead, self.listStatus.failure == nil,
                held.permit.deadline.map({ $0 < read + ListStatus.staleAfter }) ?? false
            {
                _ = await self.renewReplayPermit()
            }
            await self.withdrawEndedPermits()
        }
    }

    /// Asks for a viewing permit again and puts it under the open game in place. A stepping task, the wake before the
    /// deadline and a command can all ask at once, so one renewal runs at a time and the others wait for it.
    func renewReplayPermit() async -> Bool {
        if let permitRenewal {
            // A read ends by coming back here, and the renewal may be waiting on that read. It finishes the job itself.
            if Self.inReadChain || Self.inRenewal { return false }
            return await permitRenewal.value
        }
        let task = Task { [weak self] in await Self.$inRenewal.withValue(true) { await self?.renewOnce() ?? false } }
        permitRenewal = task
        let renewed = await task.value
        permitRenewal = nil
        return renewed
    }

    /// The new player takes the old one's place at the same move, and a game that is playing goes on playing: its
    /// wait for the next move is not started again, so a long think keeps its time.
    private func renewOnce() async -> Bool {
        guard let held = replaySession else { return false }
        await refreshListIfStale()
        guard replaySession?.id == held.id else { return false }
        switch await lock.viewingPermit(for: held.record, at: clock.now()) {
        case .failure(let refusal):
            let subject = held.mode == .review ? "Review" : "Watch"
            closeReplay(announcing: Words.refusal(refusal, closing: subject))
            return false
        case .success(let permit):
            let player = PGNPlayer(permit: permit, lock: lock)
            var ply = -1
            // The stepping task may move the old player while the new one is being placed, so place it until they agree.
            while let current = replaySession, current.id == held.id {
                let standing = await current.player.ply
                if standing == ply { break }
                ply = standing
                _ = await player.move(toPly: ply)
            }
            guard replaySession?.id == held.id, permit.isValid else { return false }
            replaySession?.permit = permit
            replaySession?.player = player
            await refreshReplay()
            return true
        }
    }

    // Stepping

    func stepReplay(_ direction: StepDirection) async {
        guard replaySession != nil, await ensureReplayPermit(), var held = replaySession else { return }
        await pauseReplay()
        let ply = await held.player.ply
        let total = held.record.moves.count
        let target: Int
        switch direction {
        case .back: target = max(0, ply - 1)
        case .forward: target = min(total, ply + 1)
        case .start: target = 0
        case .end: target = total
        }
        _ = await held.player.move(toPly: target)
        guard let current = replaySession, current.id == held.id else { return }
        held = current
        held.announcement = nil
        clearEvaluation(&held)
        replaySession = held
        await refreshReplay()
    }

    private func ensureReplayPermit() async -> Bool {
        guard let held = replaySession else { return false }
        return held.permit.isValid ? true : await renewReplayPermit()
    }

    private func clearEvaluation(_ held: inout ReplaySession) {
        held.evaluationTask?.cancel()
        held.evaluation = nil
        held.evaluationLine = nil
        held.isEvaluating = false
        held.evaluationPermit = nil
    }

    // Watch

    public func watchPlayPause() async {
        guard let held = replaySession, held.mode == .watch else { return }
        if held.isPlaying { await pauseReplay() } else { await watchPlay() }
        await refreshReplay()
    }

    public func watchPlay() async {
        guard replaySession?.mode == .watch, await ensureReplayPermit(), let opened = replaySession else { return }
        if await opened.player.ply >= opened.record.moves.count { _ = await opened.player.move(toPly: 0) }
        // Copied after the last wait, so what is written back holds the permit and player the session has now.
        guard var held = replaySession, held.id == opened.id else { return }
        held.generation += 1
        held.isPlaying = true
        held.announcement = nil
        clearEvaluation(&held)
        let generation = held.generation
        let delays = PlaybackDelays.delays(for: held.record, pace: PaceScale.pace(at: held.speed, hasClocks: held.hasClocks))
        held.playTask?.cancel()
        held.playTask = Self.apart { [weak self] in await self?.drive(delays: delays, generation: generation) }
        replaySession = held
        await refreshReplay()
    }

    /// One sleep per move and no polling. The permit is checked by the player when it moves, and the lock's change
    /// stream and the deadline wake close the replay between moves.
    private func drive(delays: [Duration], generation: Int) async {
        while !Task.isCancelled {
            guard let held = replaySession, held.generation == generation else { return }
            let ply = await held.player.ply
            guard ply < held.record.moves.count, ply < delays.count else { break }
            do { try await clock.sleep(delays[ply]) } catch { return }
            guard replaySession?.generation == generation else { return }
            guard await stepForward(generation) else { break }
            await refreshReplay()
        }
        await playEnded(generation)
    }

    /// One move forward for the stepping task. When the permit has ended under the player, another is taken and the
    /// player that replaces it makes the move, so a renewal never stops a game that is playing.
    private func stepForward(_ generation: Int) async -> Bool {
        for _ in 0..<4 {
            guard let current = replaySession, current.generation == generation else { return false }
            if await current.player.forward() != nil { return true }
            let replaced = replaySession.map { $0.player !== current.player } ?? false
            guard !current.permit.isValid || replaced else { return false }
            if !replaced { _ = await renewReplayPermit() }
        }
        return false
    }

    private func playEnded(_ generation: Int) async {
        guard replaySession?.generation == generation else { return }
        replaySession?.isPlaying = false
        await refreshReplay()
    }

    func pauseReplay() async {
        guard var held = replaySession else { return }
        held.generation += 1
        held.isPlaying = false
        held.playTask?.cancel()
        replaySession = held
        await held.player.pause()
    }

    /// Sets the speed from the slider's position, resting on a stop, and carries on from where it is if it was playing.
    public func setWatchSpeed(_ position: Double) async {
        guard var held = replaySession, held.mode == .watch else { return }
        held.speed = PaceScale.snapped(position, hasClocks: held.hasClocks)
        let wasPlaying = held.isPlaying
        replaySession = held
        if wasPlaying { await watchPlay() } else { await refreshReplay() }
    }

    // Evaluation, on request only

    public func requestEvaluation() async {
        guard var held = replaySession, let service = services.evaluation else {
            replaySession?.evaluationLine = "Evaluations are not set up here. Step through the game and judge it yourself, or try again after an update."
            await refreshReplay()
            return
        }
        guard await ensureReplayPermit() else { return }
        await refreshListIfStale()
        guard let asked = replaySession, asked.id == held.id else { return }
        let position = await asked.player.position
        let answer = await lock.evaluationPermit(for: position, in: asked.record, at: clock.now())
        guard let latest = replaySession, latest.id == asked.id else { return }
        held = latest
        switch answer {
        case .failure(let refusal):
            clearEvaluation(&held)
            held.evaluationLine = Words.refusal(refusal, closing: "The evaluation")
            replaySession = held
        case .success(let permit):
            held.evaluationTask?.cancel()
            held.evaluation = nil
            held.evaluationLine = nil
            held.isEvaluating = true
            held.evaluationPermit = permit
            let id = held.id
            let stream = service.evaluate(permit)
            held.evaluationTask = Task { [weak self] in
                do {
                    for try await answer in stream { self?.received(answer, for: permit, in: id) }
                    self?.evaluationFinished(permit, in: id, failure: nil)
                } catch {
                    self?.evaluationFinished(permit, in: id, failure: Words.evaluationFailure(error))
                }
            }
            replaySession = held
        }
        await refreshReplay()
    }

    /// Stops the engine and clears what it showed, on the player's word.
    public func stopEvaluation() async {
        guard var held = replaySession else { return }
        clearEvaluation(&held)
        replaySession = held
        await refreshReplay()
    }

    private func received(_ answer: Evaluation, for permit: EvaluationPermit, in id: String) {
        guard replaySession?.id == id, permit.isValid else { return }
        replaySession?.evaluation = answer
        Task { await refreshReplay() }
    }

    private func evaluationFinished(_ permit: EvaluationPermit, in id: String, failure: String?) {
        guard replaySession?.id == id else { return }
        replaySession?.isEvaluating = false
        if let failure, replaySession?.evaluation == nil { replaySession?.evaluationLine = failure }
        Task { await refreshReplay() }
    }

    // The value the views draw

    func refreshReplay() async {
        guard let held = replaySession else {
            replay = nil
            return
        }
        guard held.permit.isValid else {
            replay = nil
            _ = await renewReplayPermit()
            return
        }
        let evaluationLive = held.evaluationPermit?.isValid ?? false
        let ply = await held.player.ply
        let step = await held.player.current
        guard let current = replaySession, current.id == held.id, current.permit.isValid else { return }
        let record = held.record
        let total = record.moves.count
        let position = record.positions[min(ply, total)]
        let isEnd = ply == total

        var board = BoardModel(
            position: position, orientation: flipped ? held.bottom.opposite : held.bottom,
            lastMove: step?.move.move, checkSquare: Presenter.checkSquare(position),
            resultPlates: isEnd ? Presenter.resultPlates(Self.result(of: record), in: position) : [],
            movableSide: nil
        )
        board.isFinished = true
        board.viewingEarlier = !isEnd

        let bottom = board.orientation
        let status: String
        if let announcement = held.announcement {
            status = announcement
        } else if ply == 0 {
            status = held.mode == .review ? "Review. Start of the game." : "Start of the game."
        } else {
            let prefix = held.mode == .review ? "Review. " : ""
            status = prefix + MoveCount.text(ply: ply, total: total) + "." + (isEnd ? " " + (Self.result(of: record)?.statusLine ?? "") : "")
        }

        var controls: WatchControls?
        if held.mode == .watch {
            let pace = PaceScale.pace(at: held.speed, hasClocks: held.hasClocks)
            controls = WatchControls(
                hasClocks: held.hasClocks,
                kindLine: held.hasClocks ? "Clock times from the broadcast" : "No move times were recorded",
                speedPosition: held.speed, speedLabel: PaceScale.label(for: pace), isPlaying: held.isPlaying,
                isFinished: isEnd
            )
        }
        let shownAt = clock.now()
        replay = ReplayState(
            id: held.id, mode: held.mode, title: held.title, detail: held.detail, board: board,
            top: replayStrip(bottom.opposite, record: record, ply: ply, step: step, at: shownAt),
            bottom: replayStrip(bottom, record: record, ply: ply, step: step, at: shownAt),
            statusLine: status,
            moves: Presenter.moveRows(
                start: record.start, moves: record.moves.map(\.move), positions: record.positions
            ),
            ply: ply, plyCount: total, watch: controls, evaluation: evaluationLive ? held.evaluation : nil,
            evaluationLine: held.evaluationLine, isEvaluating: held.isEvaluating
        )
        applyReviewDepth(current)
    }

    private func replayStrip(
        _ side: Side, record: GameRecord, ply: Int, step: PlayerStep?, at now: ContinuousClock.Instant
    ) -> StripState {
        let prefix = Array(record.positions.prefix(ply + 1))
        let moves = Array(record.moves.prefix(ply).map(\.move))
        let name = Library.displayName(record.tags[side == .white ? "White" : "Black"] ?? (side == .white ? "White" : "Black"))
        let rating = record.tags[side == .white ? "WhiteElo" : "BlackElo"].flatMap { Int($0) }
        let snap = GameSnapshot(
            id: "replay", kind: .local, positions: prefix, moves: moves, playerSide: .white,
            players: [side: PlayerInfo(name: name, rating: rating)]
        )
        let remaining = step.flatMap { side == .white ? $0.whiteClock : $0.blackClock }
        let first = record.moves.compactMap(\.clock).first
        let display = remaining.map {
            ClockDisplay(
                reading: ClockReading(remaining: $0, learnedAt: now), runs: false,
                scale: .realTime(initial: max(first ?? $0, $0))
            )
        }
        return StripState(
            side: side, name: name, title: nil, rating: rating, taken: snap.taken(by: side),
            lead: max(0, snap.materialLead(for: side)), clock: display, isToMove: prefix.last?.sideToMove == side
        )
    }

    static func result(of record: GameRecord) -> GameResult? {
        switch record.tags["Result"] {
        case "1-0": return GameResult(outcome: .win(.white), reason: .other)
        case "0-1": return GameResult(outcome: .win(.black), reason: .other)
        case "1/2-1/2": return GameResult(outcome: .draw, reason: .other)
        default: return nil
        }
    }
}
