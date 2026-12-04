import AppKit
import Design
import Foundation
import Testing

@testable import BedfordApp

@MainActor
enum OverlayStillRig {
    static let hostSize = CGSize(width: 720, height: 640)

    /// A window with a field behind it, a view that holds focus, and the overlay host over both.
    struct Stage {
        let window: NSWindow
        let host: NSView
        let overlays: OverlayHost
        let focused: NSView
    }

    static func stage(_ model: AppModel, ink: OverlayInk) -> Stage {
        var overlays: OverlayHost?
        var focused: NSView?
        let (window, host) = OverlayRender.window(size: hostSize, ink: ink) { host in
            let field = FocusableView(frame: CGRect(x: 40, y: 400, width: 200, height: 40))
            field.layer?.backgroundColor = ink.cg(.surface)
            host.addSubview(field)
            focused = field
            let layer = OverlayHost(model: model, settings: OverlaySettings(defaults: nil))
            layer.ink = ink
            host.addSubview(layer)
            layer.layOut(in: CGRect(origin: .zero, size: hostSize))
            overlays = layer
        }
        return Stage(window: window, host: host, overlays: overlays!, focused: focused!)
    }

    static func capture(_ stage: Stage, name: String) -> CGImage? {
        stage.overlays.layOut(in: CGRect(origin: .zero, size: hostSize))
        guard let image = OverlayRender.image(of: stage.host) else { return nil }
        OverlayRender.write(image, named: name)
        return image
    }
}

final class FocusableView: OverlayView {
    override var acceptsFirstResponder: Bool { true }
}

@MainActor
@Suite("Overlay stills")
struct OverlayStillsTests {
    private static let inks: [(String, OverlayInk)] = [("graphite", OverlayInk(.graphite)), ("day", OverlayInk(.day))]

    @Test("New game for each kind")
    func newGame() async throws {
        let harness = Harness.make()
        await harness.model.start()
        for (name, ink) in Self.inks {
            let stage = OverlayStillRig.stage(harness.model, ink: ink)
            stage.overlays.present(.newGame)
            let card = try #require(stage.overlays.card as? NewGameCard)
            for kind in NewGameKind.allCases {
                card.edit { $0.kind = kind }
                if kind == .namedPlayer { card.edit { $0.username = "Marit" } }
                let image = try #require(OverlayStillRig.capture(stage, name: "newgame-\(kind.rawValue)-\(name)"))
                #expect(OverlayRender.inkShare(image) > 0.05)
            }
            card.edit {
                $0.kind = .realTime
                $0.minutes = 5
                $0.increment = 3
            }
            _ = OverlayStillRig.capture(stage, name: "newgame-refused-\(name)")
        }
    }

    @Test("The palette, empty and filtered")
    func palette() async throws {
        let harness = Harness.make()
        await harness.model.start()
        for (name, ink) in Self.inks {
            let stage = OverlayStillRig.stage(harness.model, ink: ink)
            stage.overlays.present(.palette)
            _ = OverlayStillRig.capture(stage, name: "palette-all-\(name)")
            let card = try #require(stage.overlays.card as? PaletteCard)
            card.type("re")
            _ = OverlayStillRig.capture(stage, name: "palette-filtered-\(name)")
        }
    }

    @Test("Settings, in the demo and signed in")
    func settings() async throws {
        let harness = Harness.make()
        await harness.model.start()
        for (name, ink) in Self.inks {
            let stage = OverlayStillRig.stage(harness.model, ink: ink)
            stage.overlays.present(.settings)
            _ = OverlayStillRig.capture(stage, name: "settings-\(name)")
        }
        let real = Harness.make(isDemo: false)
        await real.model.start()
        let stage = OverlayStillRig.stage(real.model, ink: OverlayInk(.graphite))
        stage.overlays.present(.settings)
        _ = OverlayStillRig.capture(stage, name: "settings-account-graphite")
    }

    @Test("The signed-out surface")
    func signedOut() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        await harness.model.start()
        for (name, ink) in Self.inks {
            var view: SignedOutView?
            let (window, host) = OverlayRender.window(size: CGSize(width: 640, height: 480), ink: ink) { host in
                let surface = SignedOutView(model: harness.model)
                surface.ink = ink
                host.addSubview(surface)
                surface.layOut(in: CGRect(x: 0, y: 0, width: 640, height: 480))
                view = surface
            }
            withExtendedLifetime((window, view)) {}
            let image = try #require(OverlayRender.image(of: host))
            OverlayRender.write(image, named: "signedout-\(name)")
        }
    }
}
