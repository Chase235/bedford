import AppKit
import Design
import QuartzCore
import Rules

/// A source of frames the board can start and stop: the system's display link, or a stand-in in tests.
@MainActor
protocol FrameLink: AnyObject {
    func invalidate()
}

@MainActor
final class DisplayLinkHandle: NSObject, FrameLink {
    weak var view: BoardView?
    var link: CADisplayLink?

    @objc func tick(_ link: CADisplayLink) {
        view?.linkTick(timestamp: link.timestamp)
    }

    func invalidate() {
        link?.invalidate()
        link = nil
    }
}

extension BoardView {
    @discardableResult
    func after(_ delay: Double, keep: Bool = false, _ run: @escaping @MainActor () -> Void) -> Int {
        let id = nextId
        nextId += 1
        scheduled.append(Scheduled(id: id, due: clock + delay, keep: keep, run: run))
        updateDriver()
        return id
    }

    func tween(
        _ duration: Double, curve: Bezier? = .mark, response: SpringResponse? = nil,
        update: @escaping @MainActor (Double) -> Void, done: (@MainActor () -> Void)? = nil
    ) {
        tweens.append(Tween(start: clock, duration: duration, curve: curve, response: response, update: update, done: done))
        updateDriver()
    }

    var nextDelay: Double? { scheduled.map(\.due).min().map { max(0, $0 - clock) } }

    /// True while a piece is in the hand, a spring has not settled, or a tween is running.
    public var needsFrames: Bool {
        press != nil || !tweens.isEmpty || allNodes.contains(where: \.isActive)
    }

    /// Nothing moves and nothing is scheduled.
    public var isAtRest: Bool { !needsFrames && scheduled.isEmpty }

    public var displayLinkIsRunning: Bool { link != nil }

    /// False while nobody can see the window, or there is none, when a display link would never tick.
    var windowShowsFrames: Bool {
        if let windowVisibleOverride { return windowVisibleOverride }
        guard let window else { return false }
        return window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    func systemLink() -> (any FrameLink)? {
        let handle = DisplayLinkHandle()
        handle.view = self
        guard window != nil else { return nil }
        let made = displayLink(target: handle, selector: #selector(DisplayLinkHandle.tick(_:)))
        made.add(to: .main, forMode: .common)
        handle.link = made
        return handle
    }

    func stopLink() {
        link?.invalidate()
        link = nil
    }

    func updateDriver() {
        guard drivesItself else { return }
        if needsFrames {
            wakeTimer?.invalidate()
            wakeTimer = nil
            if !windowShowsFrames, press == nil {
                stopLink()
                queueHiddenSettle()
                return
            }
            guard link == nil else { return }
            guard let made = linkFactory?(self) ?? systemLink() else { return }
            lastStamp = 0
            link = made
            displayLinkStarts += 1
        } else {
            stopLink()
            guard let delay = nextDelay else {
                wakeTimer?.invalidate()
                wakeTimer = nil
                return
            }
            wakeTimer?.invalidate()
            wakeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.wakeTimer = nil
                    self.fire()
                }
            }
        }
    }

    /// One hop on the main queue, so a settle never runs inside the call that scheduled the motion.
    func queueHiddenSettle() {
        guard !hiddenSettleQueued else { return }
        hiddenSettleQueued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hiddenSettleQueued = false
                if self.needsFrames, !self.windowShowsFrames, self.press == nil { self.settleInFlight() }
                self.updateDriver()
            }
        }
    }

    func linkTick(timestamp stamp: CFTimeInterval) {
        let dt = lastStamp == 0 ? 1.0 / 60 : min(stamp - lastStamp, 1.0 / 20)
        lastStamp = stamp
        step(dt)
        if !needsFrames { updateDriver() }
    }

    /// The wake timer's work: bring the clock to the next due item and run what is due.
    func fire() {
        if let due = scheduled.map(\.due).min() { clock = max(clock, due) }
        step(0)
        updateDriver()
    }

    /// Runs the clock by `seconds` in frames of at most a sixtieth. For tools and tests that own the clock.
    public func advance(by seconds: Double) {
        var left = seconds
        while left > 1e-9 {
            let dt = min(left, 1.0 / 60)
            step(dt)
            left -= dt
        }
    }

    func step(_ dt: Double) {
        framesStepped += 1
        clock += dt
        if scheduled.contains(where: { $0.due <= clock }) {
            let due = scheduled.filter { $0.due <= clock }.sorted { $0.due < $1.due }
            scheduled.removeAll { $0.due <= clock }
            for item in due { item.run() }
        }

        if !tweens.isEmpty {
            // A closure may start a tween of its own, which waits for the next frame.
            let current = tweens
            tweens = []
            var finished: [Tween] = []
            for t in current {
                let elapsed = clock - t.start
                if let response = t.response {
                    t.update(response.value(at: elapsed))
                    if elapsed >= response.duration { finished.append(t) } else { tweens.append(t) }
                } else {
                    let p = t.duration <= 0 ? 1 : min(1, elapsed / t.duration)
                    t.update(t.curve?.value(p) ?? p)
                    if p >= 1 { finished.append(t) } else { tweens.append(t) }
                }
            }
            for t in finished { t.done?() }
        }

        let q = Double(geometry.q)
        let reduce = reduceMotion
        for node in allNodes {
            node.step(dt)
            if reduce { node.lift.cut(to: node.lift.target) }
            if let victim = node.victim, victim.gone.target == 0,
                hypot(node.px.x - victim.px.x, node.py.x - victim.py.x) < q
            {
                victim.gone.target = 1
                if reduce { victim.gone.cut(to: 1) }
            }
            if node.lowerPending, victimClear(node) {
                node.lowerPending = false
                node.lift.target = 0
            }
            if let t = node.travel, node.lift.target > 0.5, victimClear(node) {
                let total = hypot(t.to.x - t.from.x, t.to.y - t.from.y)
                let left = hypot(t.to.x - node.px.x, t.to.y - node.py.x)
                if total < 1 || 1 - left / total >= 0.6 {
                    node.lift.target = 0
                    node.travel = nil
                }
            }
            if let contact = node.onContact, !node.held, node.lift.target == 0, !node.lowerPending, victimClear(node),
                node.risePoints(env) < 0.5
            {
                node.onContact = nil
                contact()
            }
        }
        reapExiting()
        renderAll()
    }

    /// Takes finished exits off the board. Touching `exiting` drops the node cache, so only when there is one.
    func reapExiting() {
        guard !exiting.isEmpty else { return }
        exiting.removeAll { n in
            let done = n.gone.target == 1 && n.isClear
            if done { n.detach() }
            return done
        }
    }

    func victimClear(_ node: PieceNode) -> Bool { node.victim?.isClear ?? true }
}
