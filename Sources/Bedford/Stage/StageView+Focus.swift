import AppKit
import Design
import QuartzCore

/// Focus: the board alone, centered, with a way out always on screen (spec/09-features/focus.md).
extension StageView {
    func installFocus() {
        leaveFocus.set(icon: .arrowsIn, title: "Leave focus", key: "Esc")
        leaveFocus.onPress = { [weak self] in self?.model.leaveFocus() }
        leaveFocus.isHidden = true
        addSubview(leaveFocus)
    }

    func placeLeaveFocus(in area: CGRect) {
        let inset = StageMetrics.pageInset
        let width = ceil(leaveFocus.fittingWidth)
        leaveFocus.frame = CGRect(x: area.maxX - inset - width, y: area.minY + inset, width: width, height: 32)
    }

    /// Lays the stage out again when focus begins or ends. In a window already full screen the board glides between its
    /// two places, and otherwise the system's own full-screen slide carries it.
    func layOutFocus() {
        guard model.focusIsOn != focusIsLaidOut else { return }
        let parts = [boardView, coordinates] as [NSView]
        let old = parts.map(\.frame)
        focusIsLaidOut = model.focusIsOn
        focusLineShows = false
        relayout()
        // The button that was pressed is hidden now, and the keyboard goes back to the board.
        focusPending = true
        clocksNeedArming = true
        guard hasSynced, model.isFullScreen, !reduceMotion, model.surface != .overview else { return }
        for (part, from) in zip(parts, old) { glide(part, from: from) }
    }

    private func glide(_ view: NSView, from old: CGRect) {
        guard let layer = view.layer, view.frame.width > 0, old.width > 0 else { return }
        let new = view.frame, scale = old.width / new.width, anchor = layer.anchorPoint
        let move = CATransform3DMakeTranslation(
            old.minX - new.minX - anchor.x * new.width * (1 - scale), old.minY - new.minY - anchor.y * new.height * (1 - scale), 0)
        layer.add(spring("transform", from: NSValue(caTransform3D: CATransform3DScale(move, scale, scale, 1)), to: NSValue(caTransform3D: CATransform3DIdentity)), forKey: "focus")
    }

    private func spring(_ path: String, from: Any, to: Any) -> CASpringAnimation {
        let move = CASpringAnimation(perceptualDuration: Motion.relayout.perceptualDuration, bounce: 0)
        move.keyPath = path
        move.fromValue = from
        move.toValue = to
        move.duration = move.settlingDuration
        return move
    }

    /// Sets what shows while focus is on, after a sync has set it for the surface.
    func showFocus() {
        let on = focusIsLaidOut
        header.isHidden = on
        dotGrid.isHidden = on
        leaveFocus.isHidden = !on
        evaluationBar.alphaValue = on ? 0 : 1
        for strip in [topStrip, bottomStrip] { strip.clockOnly = on }
        defer {
            if on || clocksNeedArming { armClockTimer() }
            clocksNeedArming = false
        }
        guard on else { return }
        overviewContainer.isHidden = true
        column.isHidden = true
        let timed = model.play?.kind == .realTime && { if case .game = model.surface { true } else { false } }()
        topStrip.isHidden = !timed
        bottomStrip.isHidden = !timed
        let speaks = lineSpeaks
        statusLine.isHidden = !speaks
        if speaks, !focusLineShows, !reduceMotion, let layer = statusLine.layer {
            layer.add(spring("transform.translation.y", from: StageMetrics.textGap, to: 0), forKey: "focusRise")
            layer.add(spring("opacity", from: 0, to: 1), forKey: "focusFade")
        }
        focusLineShows = speaks
    }

    /// Whether the line under the board has something to say or to ask.
    private var lineSpeaks: Bool {
        guard pendingStatus == nil, !boardView.isHidden else { return false }
        let content = statusLine.content
        if !content.actions.isEmpty || content.isResult { return true }
        switch model.surface {
        case .game: return model.play?.statusRests == false
        case .puzzle: return true
        case .review, .watch, .overview: return false
        }
    }

    /// Centered under the board, as wide as its words and buttons, and clear of the clock in a real-time game.
    func placeFocusLine() {
        let row = geometry.bottomStrip
        let room = row.width - (bottomStrip.isHidden ? 0 : 2 * (bottomStrip.reservedForClock + StageMetrics.textGap))
        let width = min(statusLine.requiredWidth + StageMetrics.textGap, room).rounded(.up)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        statusLine.isInline = true
        bottomStrip.frame = row.offsetBy(dx: contentOrigin.x, dy: contentOrigin.y)
        bottomStrip.reservedRight = 0
        statusLine.frame = CGRect(
            x: contentOrigin.x + (row.midX - width / 2).rounded(.down), y: contentOrigin.y + row.minY, width: width, height: row.height)
        CATransaction.commit()
    }
}
