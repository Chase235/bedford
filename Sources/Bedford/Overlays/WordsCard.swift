import AppKit
import Design
import Lichess

/// Chat with the opponent, or the player's note on this game: a few plain lines and one field.
final class WordsCard: OverlayCardView, OverlayCard {
    enum Mode: Sendable, Hashable { case chat, note }

    static let shownLines = 8

    let model: AppModel
    let mode: Mode
    let entry: OverlayField
    private var watch: ModelWatch?

    init(model: AppModel, mode: Mode) {
        self.model = model
        self.mode = mode
        entry = OverlayField(
            label: mode == .chat ? "Message" : "Note", hint: mode == .chat ? "Say something" : "A note to yourself",
            ink: OverlayInk())
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
        addSubview(entry)
        entry.onReturn = { [weak self] in self?.commit() }
        entry.onEscape = { [weak self] in self?.onClose?() }
        entry.onChange = { [weak self] text in self?.hold(text) }
        if mode == .note { entry.text = model.words.note }
    }

    var title: String {
        switch mode {
        case .chat: model.opponentName.map { "Chat with \($0)" } ?? "Chat"
        case .note: "Note for this game"
        }
    }

    /// The last lines of the room, oldest first. Each is one plain line.
    var lines: [String] {
        guard mode == .chat else { return [] }
        return model.words.chat.suffix(Self.shownLines).map(\.line)
    }

    var hint: String {
        switch mode {
        case .chat: model.words.chatNotice ?? "Return sends. Escape closes. Only your opponent reads this."
        case .note: "Return or a click outside keeps it. Escape discards. It stays on this Mac."
        }
    }

    var openingFocus: NSView? { entry.field }
    override var tabStops: [NSView] { [entry.field] }

    override func inkDidChange() { entry.ink = ink }

    private var limit: Int { mode == .chat ? LichessClient.chatLimit : WordsText.noteLimit }

    private func hold(_ text: String) {
        if text.count > limit { entry.text = String(text.prefix(limit)) }
    }

    /// Return says the line and keeps the card open for the answer, or keeps the note and closes.
    func commit() {
        let text = entry.text
        switch mode {
        case .chat:
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            entry.text = ""
            Task { [model] in await model.sendChat(text) }
        case .note:
            model.setNote(text)
            onClose?()
        }
    }

    /// Keeps the note when its text differs from the kept one. Chat has nothing to keep.
    func keepChangedNote() {
        guard mode == .note else { return }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text != model.words.note { model.setNote(entry.text) }
    }

    func opened() {
        sync()
        watch = ModelWatch(read: { [model] in _ = model.words }, onChange: { [weak self] in self?.sync() })
    }

    func close() {
        watch?.stop()
        watch = nil
    }

    func sync() {
        setAccessibilityValue(lines.isEmpty ? nil : lines.joined(separator: ". "))
        needsDisplay = true
        if let host = superview { place(in: host.bounds.size) }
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
        if mode == .chat {
            let row = OverlayFonts.lineHeight(OverlayRoles.body)
            let shown = lines
            if shown.isEmpty {
                items.append(
                    DrawnText(text: "No messages yet.", role: OverlayRoles.dim, rect: CGRect(x: pad, y: y, width: inner, height: row)))
                y += row
            }
            for line in shown {
                items.append(DrawnText(text: line, role: OverlayRoles.body, rect: CGRect(x: pad, y: y, width: inner, height: row)))
                y += row + OverlayMetrics.labelGap
            }
            y += OverlayMetrics.sectionGap - (shown.isEmpty ? 0 : OverlayMetrics.labelGap)
        }
        if !measuring { entry.frame = CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.controlHeight) }
        y += OverlayMetrics.controlHeight + OverlayMetrics.labelGap
        let label = OverlayFonts.lineHeight(OverlayRoles.label)
        items.append(DrawnText(text: hint, role: OverlayRoles.labelDim, rect: CGRect(x: pad, y: y, width: inner, height: label)))
        y += label + pad
        if !measuring { drawn = items }
        return y
    }
}
