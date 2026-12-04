import Foundation

extension AppModel {
    static let soundOffKey = "bedford.soundOff"
    static let dockBadgeOffKey = "bedford.dockBadgeOff"
    static let menuBarOnKey = "bedford.menuBarOn"

    /// Reads the switches that outlive a launch. Sound and the badge default to on, the menu bar icon to off.
    func readSwitches() {
        soundIsOn = !(defaults?.bool(forKey: Self.soundOffKey) ?? false)
        dockBadgeIsOn = !(defaults?.bool(forKey: Self.dockBadgeOffKey) ?? false)
        menuBarIsOn = defaults?.bool(forKey: Self.menuBarOnKey) ?? false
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

    public func setMenuBar(on: Bool) {
        guard on != menuBarIsOn else { return }
        menuBarIsOn = on
        defaults?.set(on, forKey: Self.menuBarOnKey)
    }
}
