import FairPlay
import Foundation
import Review
import Rules

extension AppModel {
    /// Starts a whole-game pass, or stops the one that is running.
    public func toggleAnalysis() async {
        if replaySession?.depth.isRunning == true { await stopAnalysis() } else { await analyseGame() }
    }

    /// Evaluates every position of the open game, one at a time, each under its own evaluation permit.
    public func analyseGame() async {
        guard let asked = replaySession, asked.mode == .review else { return }
        guard let service = services.evaluation else {
            replaySession?.depth.note = ReviewDepthWords.notSetUp
            await refreshReplay()
            return
        }
        if !asked.permit.isValid, !(await renewReplayPermit()) { return }
        // The engine serves one search, and the foot offers one Stop.
        await stopEvaluation()
        guard var held = replaySession, held.id == asked.id else { return }
        held.depth.endRun(note: nil)
        held.depth.isRunning = true
        let id = held.id, generation = held.depth.generation
        held.depth.task = Self.apart { [weak self] in
            await self?.runAnalysis(id: id, generation: generation, service: service)
        }
        replaySession = held
        await refreshReplay()
    }

    /// Ends a running pass on the player's word. A finished result stays.
    public func stopAnalysis() async {
        guard var held = replaySession, held.depth.isRunning else { return }
        held.depth.endRun(note: nil)
        replaySession = held
        await refreshReplay()
    }

    private func runAnalysis(id: String, generation: Int, service: EvaluationService) async {
        guard let record = replaySession?.record else { return }
        func current() -> Bool {
            !Task.isCancelled && replaySession?.id == id && replaySession?.depth.generation == generation
        }
        var scores: [Score] = []
        var choices: [Move?] = []
        for (index, position) in record.positions.enumerated() {
            if let final = GameAnalysis.finalScore(of: position) {
                scores.append(final)
                choices.append(nil)
                continue
            }
            var answer: Evaluation?
            // A permit that ends on the list's age is asked for once more. One that the lock refuses ends the pass.
            for _ in 0..<2 where answer == nil {
                await refreshListIfStale()
                guard current() else { return }
                let asked = await lock.evaluationPermit(for: position, in: record, at: clock.now())
                guard current() else { return }
                switch asked {
                case .failure(let refusal):
                    return await endAnalysis(id, generation, note: Words.refusal(refusal, closing: "The analysis"))
                case .success(let permit):
                    replaySession?.depth.permit = permit
                    replaySession?.depth.done = index
                    await refreshReplay()
                    do {
                        answer = try await service.settled(permit)
                    } catch EvaluationError.permitEnded {
                        continue
                    } catch is CancellationError {
                        return
                    } catch {
                        guard current() else { return }
                        return await endAnalysis(id, generation, note: Words.evaluationFailure(error))
                    }
                }
            }
            guard current() else { return }
            guard let answer else { return await endAnalysis(id, generation, note: ReviewDepthWords.withdrawn) }
            scores.append(answer.score)
            choices.append(answer.lines.first?.moves.first)
        }
        guard current(), var held = replaySession else { return }
        held.depth.result = GameAnalysis(
            scores: scores, engineChoices: choices, played: record.moves.map(\.move), firstMover: record.start.sideToMove)
        held.depth.isRunning = false
        held.depth.task = nil
        replaySession = held
        await refreshReplay()
    }

    private func endAnalysis(_ id: String, _ generation: Int, note: String?) async {
        guard var held = replaySession, held.id == id, held.depth.generation == generation else { return }
        held.depth.endRun(note: note)
        replaySession = held
        await refreshReplay()
    }

    /// Called after every change of the lock's knowledge. The lock is asked again. When it refuses, the pass stops
    /// and everything it showed goes. When it grants, a finished result rests on the new permit.
    func withdrawEndedAnalysis() async {
        guard let held = replaySession, held.depth.isRunning || held.depth.result != nil else { return }
        let position = held.record.positions.last ?? held.record.start
        let asked = await lock.evaluationPermit(for: position, in: held.record, at: clock.now())
        guard var latest = replaySession, latest.id == held.id, latest.depth.generation == held.depth.generation else { return }
        switch asked {
        case .success(let permit):
            guard !latest.depth.isRunning, latest.depth.result != nil else { return }
            latest.depth.permit = permit
            replaySession = latest
        case .failure:
            latest.depth.endRun(note: ReviewDepthWords.withdrawn)
            replaySession = latest
            await refreshReplay()
        }
    }

    /// Puts the review's parts on the drawn value, and asks for the opening's name once per game.
    func applyReviewDepth(_ held: ReplaySession) {
        replay?.apply(held.depth.state(plyCount: held.record.moves.count))
        guard !held.depth.openingAsked else { return }
        replaySession?.depth.openingAsked = true
        let id = held.id
        _ = Self.apart { [weak self] in
            guard let book = await OpeningBook.bundled(), let self, let open = self.replaySession, open.id == id else { return }
            let permit = open.permit
            guard let name = await Task.detached(operation: { book.name(for: permit) }).value else {
                if !permit.isValid, self.replaySession?.id == id { self.replaySession?.depth.openingAsked = false }
                return
            }
            guard self.replaySession?.id == id else { return }
            self.replaySession?.depth.opening = name
            await self.refreshReplay()
        }
    }

    // Stepping to the marked moves

    public func stepToMarked(forward: Bool) async {
        guard let shown = replay, let depth = shown.depth,
            let target = forward ? depth.nextMarked(after: shown.ply) : depth.previousMarked(before: shown.ply)
        else { return }
        await seekReplay(toPly: target)
    }

    func seekReplay(toPly target: Int) async {
        guard let opened = replaySession else { return }
        if !opened.permit.isValid, !(await renewReplayPermit()) { return }
        await pauseReplay()
        guard let placed = replaySession, placed.id == opened.id else { return }
        _ = await placed.player.move(toPly: target)
        guard var held = replaySession, held.id == opened.id else { return }
        held.announcement = nil
        held.evaluationTask?.cancel()
        held.evaluation = nil
        held.evaluationLine = nil
        held.isEvaluating = false
        held.evaluationPermit = nil
        replaySession = held
        await refreshReplay()
    }
}
