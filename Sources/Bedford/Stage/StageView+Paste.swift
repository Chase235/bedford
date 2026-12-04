import AppKit

extension StageView {
    /// Cmd-V with the keyboard on the window, not in a field: a PGN or a FEN on the pasteboard opens in Review
    /// through the same permit as a dropped file.
    @objc public func paste(_ sender: Any?) {
        guard !overlayIsOpen else { return }
        pasteGame()
    }

    @discardableResult
    func pasteGame() -> Task<ReplayOutcome, Never> {
        Task { await model.openPasted() }
    }
}
