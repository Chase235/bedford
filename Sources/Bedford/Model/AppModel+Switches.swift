import Foundation

extension AppModel {
    static let soundOffKey = "bedford.soundOff"
    static let dockBadgeOffKey = "bedford.dockBadgeOff"

    /// Reads the two switches that outlive a launch. Both default to on.
    func readSwitches() {
        soundIsOn = !(defaults?.bool(forKey: Self.soundOffKey) ?? false)
        dockBadgeIsOn = !(defaults?.bool(forKey: Self.dockBadgeOffKey) ?? false)
    }

    /// The one place sound is set, for the command and for the Settings row.
    public func setSound(on: Bool) {
        guard on != soundIsOn else { return }
        soundIsOn = on
        defaults?.set(!on, forKey: Self.soundOffKey)
    }

    public func setDockBadge(on: Bool) {
        guard on != dockBadgeIsOn else { return }
        dockBadgeIsOn = on
        defaults?.set(!on, forKey: Self.dockBadgeOffKey)
    }
}
