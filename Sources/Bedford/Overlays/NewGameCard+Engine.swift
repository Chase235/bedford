import AppKit

extension NewGameCard {
    /// The reason in words while the engine is closed and another kind is chosen, so a dimmed kind is never unexplained.
    var engineClosedLine: String? {
        state.form.kind == .engine ? nil : state.engineRefusal
    }

    /// Asks the model whether the lock would grant a practice permit now. Starting asks again, so a late answer here
    /// can only dim the kind, never open it.
    func askEngineRefusal() {
        Task { @MainActor [weak self, model] in
            let words = await model.engineGameRefusal()
            self?.setEngineRefusal(words)
        }
    }
}
