import AppKit
import Design

/// The part of a tile that answers the pointer. It draws nothing and lets every click through. Like a sidebar row it
/// listens for enter and exit only, so nothing runs while the pointer rests or moves inside a tile.
final class TileHoverView: NSView {
    static let trackingOptions: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
    static let cursor = NSCursor.pointingHand

    let tileID: String
    weak var panel: OverviewPanel?

    init(tileID: String, panel: OverviewPanel) {
        self.tileID = tileID
        self.panel = panel
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: Self.trackingOptions, owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: Self.cursor)
    }

    override func mouseEntered(with event: NSEvent) { panel?.tileEntered(tileID) }
    override func mouseExited(with event: NSEvent) { panel?.tileExited(tileID) }
}

extension OverviewPanel {
    /// How far the hover band stands outside a tile.
    static let bandOutset: CGFloat = 8

    /// A message's button answers the pointer through the same kind of view as a tile.
    static func actionHoverID(_ index: Int) -> String { "action.\(index)" }

    func tileEntered(_ id: String) {
        guard hoveredTile != id else { return }
        let redraw = id.hasPrefix("action.") || hoveredTile?.hasPrefix("action.") == true
        hoveredTile = id
        if redraw { apply() } else { syncHover() }
    }

    func tileExited(_ id: String) {
        guard hoveredTile == id else { return }
        hoveredTile = nil
        if id.hasPrefix("action.") { apply() } else { syncHover() }
    }

    func tileView(_ id: String) -> TileHoverView? { hoverViews[id] }

    /// Places one view over each tile and the band behind the hovered one. Cuts, never animates.
    func syncHover() {
        hoverHost.frame = bounds
        let items = content.items
        var live = Set<String>()
        for (index, item) in items.enumerated() {
            live.insert(item.id)
            let view = hoverViews[item.id] ?? {
                let made = TileHoverView(tileID: item.id, panel: self)
                hoverHost.addSubview(made)
                hoverViews[item.id] = made
                return made
            }()
            let frame = grid.frame(of: index).offsetBy(dx: 0, dy: -scroll)
            if view.frame != frame {
                view.frame = frame
                window?.invalidateCursorRects(for: view)
            }
            view.setAccessibilityElement(false)
        }
        if case .message = content {
            for (index, entry) in messageActions.enumerated() {
                let id = Self.actionHoverID(index)
                live.insert(id)
                let view = hoverViews[id] ?? {
                    let made = TileHoverView(tileID: id, panel: self)
                    hoverHost.addSubview(made)
                    hoverViews[id] = made
                    return made
                }()
                if view.frame != entry.frame {
                    view.frame = entry.frame
                    window?.invalidateCursorRects(for: view)
                }
                view.setAccessibilityElement(false)
            }
        }
        for (id, view) in hoverViews where !live.contains(id) {
            view.removeFromSuperview()
            hoverViews[id] = nil
            if hoveredTile == id { hoveredTile = nil }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let id = hoveredTile, !id.hasPrefix("action."), let index = items.firstIndex(where: { $0.id == id }) else {
            hoverBand.isHidden = true
            return
        }
        hoverBand.isHidden = false
        hoverBand.cornerRadius = RailMetrics.rowRadius
        hoverBand.cornerCurve = .continuous
        hoverBand.frame = grid.frame(of: index).insetBy(dx: -Self.bandOutset, dy: -Self.bandOutset)
        hoverBand.backgroundColor = palette[.rowHover]
    }

    func dropHover() {
        for view in hoverViews.values { view.removeFromSuperview() }
        hoverViews = [:]
        hoveredTile = nil
        hoverBand.isHidden = true
    }
}
