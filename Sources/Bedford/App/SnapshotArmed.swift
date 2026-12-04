import AppKit

/// The rail with a challenge row armed by its first Return: the second line reads the two keys.
@MainActor
enum SnapshotArmed {
    static func arrange(_ stage: StageView) -> Bool {
        guard stage.rail.focusList() else { return false }
        stage.rail.handle(.open)
        return stage.rail.armed != nil
    }
}
