import AppKit

/// The words a pointer resting on a part of the sidebar is told, and the screen reader's help for the same part.
/// They come from the command table, so a key changed there changes here.
@MainActor
enum RailHelp {
    static func words(_ id: CommandID, title: String? = nil) -> String {
        [title ?? id.title, id.shortcut?.display].compactMap { $0 }.joined(separator: ", ")
    }

    static var settings: String { words(.settings) }
    static var moves: String { words(.toggleRecord) }
}

extension RailPanel: @preconcurrency NSViewToolTipOwner {
    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        RailHelp.moves
    }

    /// Moves' line takes no click of its own, so a tool tip on its button would never be asked for. The panel holds it.
    func syncMovesTip(_ rect: CGRect?) {
        if movesTip?.rect == rect { return }
        if let tag = movesTip?.tag { removeToolTip(tag) }
        movesTip = rect.map { (addToolTip($0, owner: self, userData: nil), $0) }
    }
}
