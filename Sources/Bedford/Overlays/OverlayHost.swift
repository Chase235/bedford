import AppKit
import Design

/// Holds the one overlay that is open. Over the window it takes no click while nothing is open. An overlay cuts in,
/// takes focus, and on closing hands focus back to what had it and leaves on the exit spring.
final class OverlayHost: OverlayView {
    enum Kind: Sendable, Hashable { case newGame, palette, settings, chat, note, opponent, archive, findFamous, journeysOpening }

    let model: AppModel
    let settings: OverlaySettings
    var ink = OverlayInk() {
        didSet {
            guard ink != oldValue else { return }
            current?.card.ink = ink
        }
    }

    private(set) var presented: Kind?
    private var current: (kind: Kind, card: any OverlayCard)?
    private weak var returnTo: NSResponder?
    private var requests: ModelWatch?
    var reduceMotionOverride: Bool?
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    init(model: AppModel, settings: OverlaySettings = OverlaySettings()) {
        self.model = model
        self.settings = settings
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        requests = ModelWatch(read: { [model] in _ = model.viewRequest }, onChange: { [weak self] in self?.takeRequest() })
    }

    isolated deinit { requests?.stop() }

    var card: (any OverlayCard)? { current?.card }

    func layOut(in rect: CGRect) {
        frame = rect
        layoutSubtreeIfNeeded()
        current?.card.place(in: bounds.size)
    }

    override func layout() {
        super.layout()
        current?.card.place(in: bounds.size)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard presented != nil else { return nil }
        return super.hitTest(point) ?? self
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let card = current?.card, !card.frame.contains(point) { clickedOutside() }
    }

    /// A click outside closes the card. A note typed and not yet kept is kept first, so it is not lost. Escape still
    /// discards it.
    func clickedOutside() {
        (current?.card as? WordsCard)?.keepChangedNote()
        dismiss()
    }

    override func scrollWheel(with event: NSEvent) {}

    /// Chat, Note and the opponent open inside the game container when it shows; this returns true when it took one.
    var opensInline: ((Kind) -> Bool)?

    private func takeRequest() {
        guard let request = model.takeViewRequest() else { return }
        if let inline = opensInline {
            let kind: Kind? = switch request {
            case .chat: .chat
            case .note: .note
            case .opponent: .opponent
            default: nil
            }
            if let kind, inline(kind) { return }
        }
        switch request {
        case .newGame: present(.newGame)
        case .palette: present(.palette)
        case .settings: present(.settings)
        case .chat: present(.chat)
        case .note: present(.note)
        case .opponent: present(.opponent)
        case .findGame: present(.archive)
        case .findFamous: present(.findFamous)
        case .journeysOpening: present(.journeysOpening)
        }
    }

    // MARK: Presenting

    func present(_ kind: Kind) {
        if presented == kind { return }
        if presented != nil { retire(animated: false) }
        let card: any OverlayCard
        switch kind {
        case .newGame:
            card = NewGameCard(model: model)
        case .palette:
            let palette = PaletteCard(model: model)
            palette.onRun = { [weak self] id in self?.run(id) }
            card = palette
        case .settings:
            card = SettingsCard(model: model, settings: settings)
        case .chat:
            card = WordsCard(model: model, mode: .chat)
        case .note:
            card = WordsCard(model: model, mode: .note)
        case .opponent:
            card = OpponentCard(model: model)
        case .archive:
            let archive = ArchiveCard(model: model)
            archive.onOpen = { [weak self] id in self?.openArchived(id) }
            card = archive
        case .findFamous:
            let finder = GameFinderCard(model: model)
            finder.onOpenGame = { [weak self] id in self?.openGame(id) }
            card = finder
        case .journeysOpening:
            card = JourneysOpeningCard(model: model)
        }
        card.ink = ink
        card.onClose = { [weak self] in self?.dismiss() }
        if let window, returnTo == nil { returnTo = window.firstResponder }
        presented = kind
        onOpen?()
        current = (kind, card)
        addSubview(card)
        card.place(in: bounds.size)
        card.opened()
        if let window { window.makeFirstResponder(card.openingFocus ?? card) }
    }

    /// Closes the overlay, gives focus back, and lets the card leave on the exit spring.
    func dismiss() {
        guard presented != nil else { return }
        retire(animated: true)
        restoreFocus()
        onClose?()
    }

    private func restoreFocus() {
        defer { returnTo = nil }
        guard let window else { return }
        if let target = returnTo as? NSView, target.window === window {
            window.makeFirstResponder(target)
        } else if let target = returnTo, !(target is NSView) {
            window.makeFirstResponder(target)
        } else {
            window.makeFirstResponder(window.contentView)
        }
    }

    private func retire(animated: Bool) {
        guard let leaving = current else { return }
        current = nil
        presented = nil
        (leaving.card as? NewGameCard)?.close()
        (leaving.card as? SettingsCard)?.close()
        (leaving.card as? WordsCard)?.close()
        let view = leaving.card
        let reduced = reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animated, let layer = view.layer else {
            view.removeFromSuperview()
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { view.removeFromSuperview() }
        let fade: CABasicAnimation
        if reduced {
            fade = CABasicAnimation(keyPath: "opacity")
            fade.duration = Motion.reducedDissolve
        } else if case .perceptual(let duration, let bounce) = Motion.exit {
            let spring = CASpringAnimation(perceptualDuration: duration, bounce: bounce)
            spring.keyPath = "opacity"
            fade = spring
        } else {
            fade = CABasicAnimation(keyPath: "opacity")
        }
        fade.fromValue = 1
        fade.toValue = 0
        fade.isRemovedOnCompletion = false
        fade.fillMode = .forwards
        layer.opacity = 0
        layer.add(fade, forKey: "exit")
        CATransaction.commit()
    }

    private func run(_ id: CommandID) {
        dismiss()
        Task { await model.run(id) }
    }

    private func openArchived(_ id: String) {
        dismiss()
        Task { await model.openArchived(id) }
    }

    private func openGame(_ id: String) {
        dismiss()
        Task { _ = await model.openWatch(id: id) }
    }
}
