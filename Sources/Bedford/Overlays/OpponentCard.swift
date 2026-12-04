import AppKit
import Design

/// About the opponent: a name and a few numbers about a person, read once when the card opens. It shows no game,
/// no position and no opening, so it needs no permit.
final class OpponentCard: OverlayCardView, OverlayCard {
    static let readingWords = "Reading from Lichess."

    let model: AppModel
    let subject: OpponentSubject?
    private(set) var report: OpponentReport?
    private let done: OverlayButton
    private var reading: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        subject = model.opponentSubject
        done = OverlayButton(title: "Done", style: .solid, ink: OverlayInk())
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        addSubview(done)
        done.onPress = { [weak self] in self?.onClose?() }
        syncAccessibility()
    }

    var openingFocus: NSView? { done }
    override var tabStops: [NSView] { [done] }
    override func inkDidChange() { done.ink = ink }

    var isLoaded: Bool { report != nil }

    func opened() {
        guard let subject, reading == nil else { return }
        reading = Task { [weak self, model] in
            let report = await model.readOpponent(subject)
            guard !Task.isCancelled, let self else { return }
            self.show(report)
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil { reading?.cancel() }
    }

    func show(_ report: OpponentReport) {
        self.report = report
        syncAccessibility()
        if let host = superview?.bounds.size { place(in: host) }
        needsDisplay = true
    }

    private var title: String { report?.name ?? subject?.name ?? "The opponent" }

    private func syncAccessibility() {
        setAccessibilityLabel("About the opponent")
        setAccessibilityValue(report?.spoken ?? "\(title). \(Self.readingWords)")
    }

    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.formWidth, host.width - 2 * Metrics.inset))
        let height = layOut(width: width, measuring: true)
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: (host.height * OverlayMetrics.paletteTop).rounded(), width: width,
            height: height)
        layOut(width: width)
    }

    @discardableResult
    private func layOut(width: CGFloat, measuring: Bool = false) -> CGFloat {
        let pad = Metrics.padding
        let inner = width - 2 * pad
        var y = embedded ? 0 : pad
        var items: [DrawnText] = []
        if !embedded {
            items.append(
                DrawnText(text: title, role: OverlayRoles.display, rect: CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.paletteHeader)))
            y += OverlayMetrics.paletteHeader + OverlayMetrics.sectionGap
        }

        let line = OverlayFonts.lineHeight(OverlayRoles.body)
        if let report {
            let labelWidth = (inner * 0.42).rounded()
            for row in report.lines {
                items.append(DrawnText(text: row.label, role: OverlayRoles.dim, rect: CGRect(x: pad, y: y, width: labelWidth, height: line)))
                items.append(
                    DrawnText(
                        text: row.value, role: OverlayRoles.body,
                        rect: CGRect(x: pad + labelWidth, y: y, width: inner - labelWidth, height: line)))
                y += line + OverlayMetrics.labelGap
            }
            if let failure = report.failure {
                let height = ink.wrappedHeight(failure, role: OverlayRoles.body, width: inner)
                items.append(DrawnText(text: failure, role: OverlayRoles.body, rect: CGRect(x: pad, y: y, width: inner, height: height), wraps: true))
                y += height + OverlayMetrics.labelGap
            }
        } else {
            items.append(DrawnText(text: Self.readingWords, role: OverlayRoles.dim, rect: CGRect(x: pad, y: y, width: inner, height: line)))
            y += line + OverlayMetrics.labelGap
        }
        y += OverlayMetrics.sectionGap - OverlayMetrics.labelGap

        done.isHidden = embedded
        if !embedded {
            let buttonWidth = (inner - OverlayMetrics.columnGap) / 4
            done.frame = CGRect(x: pad + inner - buttonWidth, y: y, width: buttonWidth, height: OverlayMetrics.controlHeight)
            items.append(
                DrawnText(
                    text: "Escape closes.", role: OverlayRoles.label,
                    rect: CGRect(x: pad, y: y, width: inner - buttonWidth, height: OverlayMetrics.controlHeight)))
            y += OverlayMetrics.controlHeight + pad
        }
        if !measuring { drawn = items }
        return y
    }
}

extension OpponentCard {
    /// Opens the card through the command and waits for its one read, for a snapshot or a test.
    static func present(on stage: StageView) async -> Bool {
        await stage.run(.aboutOpponent)
        stage.sync()
        let shown = { (stage.overlays.card as? OpponentCard) ?? (stage.column.inline as? OpponentCard) }
        guard await Snapshot.settle({ shown()?.isLoaded == true }) else { return false }
        stage.overlays.layOut(in: stage.bounds)
        return true
    }
}
