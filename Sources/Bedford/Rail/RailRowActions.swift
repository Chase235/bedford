import CoreGraphics
import Foundation

extension RailItem {
    /// A row that carries word buttons under its two lines: a challenge answers, a held seek withdraws.
    var hasButtons: Bool { canAnswer || canWithdraw }
}

extension RailGeometry {
    /// The one button of a held seek, where a challenge's first button sits.
    static func withdrawButton(width: CGFloat) -> CGRect {
        let wide = RailFonts.width(RailWords.withdraw, font: RailFonts.name) + RailMetrics.buttonPad
        return CGRect(
            x: RailMetrics.padding - RailMetrics.rowInset, y: RailMetrics.rowHeight + 2, width: wide, height: RailMetrics.buttonHeight)
    }
}

/// The words the rail's rows add to their own lines.
enum RailWords {
    static let withdraw = "Withdraw"
    static let armed = "Return accepts. Delete declines."
    static let armedDrawn = armed.replacingOccurrences(of: ". ", with: ".\n")
    static let allFinished = "All finished games"
}

extension RailBuilder {
    /// All finished games closes the Finished group while the archive holds more games than the group shows and the
    /// command can run. It opens the finder that Cmd-F opens.
    static func finishedTail(_ model: AppModel) -> RailTail? {
        guard model.railView == .games, model.command(.findGame)?.isAvailable == true else { return nil }
        let shown = model.rows.filter { $0.group == .finished }.count
        guard model.archive.rows.count > shown else { return nil }
        return RailTail(action: .allFinished, title: RailWords.allFinished, key: CommandID.findGame.shortcut?.display)
    }
}

extension AppModel {
    /// True for a seek this Mac holds open. A correspondence seek and a challenge to a named player have no task, and
    /// Lichess lets a board token cancel neither.
    func canWithdraw(_ id: String) -> Bool { seekTasks[id] != nil }
}
