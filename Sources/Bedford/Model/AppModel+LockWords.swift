import FairPlay
import Foundation

extension AppModel {
    /// The commands that vanish during a game because the lock keeps Review and its evaluations closed.
    static let lockClosedCommands: [CommandID] = [.evaluate, .analyseGame, .nextMarked, .previousMarked]

    /// Why a command cannot run, said only when the lock is the reason. Nothing here makes a command available.
    func lockClosedWords(_ id: CommandID) -> String? {
        guard Self.lockClosedCommands.contains(id), replay == nil, !isAvailable(id) else { return nil }
        switch libraryRefusal {
        case .gameInProgress?, .realTimeInProgress?, .standingPosition?: return Words.closedInGame
        default: return nil
        }
    }
}
