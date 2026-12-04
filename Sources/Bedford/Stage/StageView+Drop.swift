import AppKit

extension StageView {
    /// The PGN files on a pasteboard, in the order they were dragged.
    static func pgnFiles(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { $0.pathExtension.lowercased() == "pgn" }
    }

    /// Opens a dropped file through the same path as the panel. Only the first is opened.
    @discardableResult
    func openDropped(_ urls: [URL]) -> Task<ReplayOutcome, Never>? {
        guard let url = urls.first else { return nil }
        return Task { await model.openPGN(file: url) }
    }

    static let dropAccepted = "Drop to open this game in Review."
    static let dropRefused = "Only PGN files open here."

    /// The line says what a drop will do while a file hovers. The overview hides the line, so it shows for the drag only.
    func showDropNote(_ text: String) {
        if statusBeforeDrop == nil { statusBeforeDrop = (statusLine.content, statusLine.isHidden) }
        statusLine.apply(StatusLineView.Content(text: text))
        statusLine.isHidden = false
        placeStatusLine()
    }

    func clearDropNote() {
        guard let saved = statusBeforeDrop else { return }
        statusBeforeDrop = nil
        statusLine.apply(saved.content)
        statusLine.isHidden = saved.hidden
        sync()
    }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let accepts = !Self.pgnFiles(on: sender.draggingPasteboard).isEmpty
        showDropNote(accepts ? Self.dropAccepted : Self.dropRefused)
        return accepts ? .copy : []
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        clearDropNote()
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        clearDropNote()
        return openDropped(Self.pgnFiles(on: sender.draggingPasteboard)) != nil
    }
}
