import AppKit
import Design

/// The New game form. It opens prefilled from the model with Rated casual, offers only what the server will accept,
/// puts the one-line reason under any choice that is refused, and starts on Return.
final class NewGameCard: OverlayCardView, OverlayCard {
    let model: AppModel
    private(set) var state: NewGameFormState
    private(set) var message: String?
    private var pendingConfirmation: String?
    private var isStarting = false

    let kindRow: OverlaySegmented
    private let daysRow: OverlaySegmented
    private let minutesRow: OverlaySegmented
    private let incrementRow: OverlaySegmented
    private let clockRow: OverlaySegmented
    private let levelRow: OverlaySegmented
    private let sideRow: OverlaySegmented
    private let ratedRow: OverlaySegmented
    private let themeRow = ThemeSwatches(frame: .zero)
    private let playerField: OverlayField
    private let positionField: OverlayField
    private let cancel: OverlayButton
    let start: OverlayButton
    private var watch: ModelWatch?

    init(model: AppModel) {
        self.model = model
        let form = model.makeNewGameForm()
        state = NewGameFormState(form: form, isSignedIn: model.isSignedIn, gamesInProgress: NewGameCard.gamesInProgress(model))
        let ink = OverlayInk()
        func row(_ label: String, _ segments: [Segment], _ selected: Int = 0) -> OverlaySegmented {
            OverlaySegmented(label: label, segments: segments, selected: selected, ink: ink)
        }
        kindRow = row("Kind of game", [])
        daysRow = row("Days per move", [])
        minutesRow = row("Minutes", [])
        incrementRow = row("Increment in seconds", [])
        clockRow = row("Clock", [Segment("Correspondence"), Segment("Real time")])
        levelRow = row("Lichess AI level", [])
        sideRow = row("Your color", [Segment("White"), Segment("Black"), Segment("Random")])
        ratedRow = row("Rated or casual", [Segment("Casual"), Segment("Rated")])
        playerField = OverlayField(label: "Player", hint: "Lichess name", ink: ink)
        positionField = OverlayField(label: "Start position", hint: "A FEN, or leave empty", ink: ink)
        cancel = OverlayButton(title: "Cancel", style: .outline, ink: ink)
        start = OverlayButton(title: "Start", style: .solid, ink: ink)
        super.init(frame: .zero)
        themeRow.theme = model.defaultBoardTheme
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel("New game")
        for view in controls { addSubview(view) }
        wire()
        syncRows()
    }

    private var controls: [NSView] {
        [kindRow, daysRow, minutesRow, incrementRow, clockRow, levelRow, playerField, positionField, sideRow, ratedRow, themeRow, cancel, start]
    }

    override var tabStops: [NSView] {
        [kindRow, playerField.field, positionField.field, daysRow, clockRow, minutesRow, incrementRow, levelRow, sideRow, ratedRow, themeRow, cancel, start]
    }

    var openingFocus: NSView? { kindRow }
    var kindRowSpoken: [String] { kindRow.segments.map(\.spoken) }

    override func inkDidChange() {
        for row in [kindRow, daysRow, minutesRow, incrementRow, clockRow, levelRow, sideRow, ratedRow] { row.ink = ink }
        playerField.ink = ink
        positionField.ink = ink
        cancel.ink = ink
        start.ink = ink
    }

    func opened() {
        refreshState()
        watch = ModelWatch(
            read: { [model] in _ = model.session; _ = model.rows.count },
            onChange: { [weak self] in self?.refreshState() })
    }

    func close() {
        watch?.stop()
        watch = nil
    }

    // MARK: State

    private func wire() {
        kindRow.onChange = { [weak self] index in self?.edit { $0.kind = NewGameKind.allCases[index] } }
        daysRow.onChange = { [weak self] index in self?.edit { $0.days = NewGameForm.allowedDays[index] } }
        minutesRow.onChange = { [weak self] index in self?.edit { $0.minutes = NewGameFormState.minutes[index] } }
        incrementRow.onChange = { [weak self] index in self?.edit { $0.increment = NewGameFormState.increments[index] } }
        clockRow.onChange = { [weak self] index in self?.edit { $0.timeMode = index == 0 ? .correspondence : .realTime } }
        levelRow.onChange = { [weak self] index in self?.edit { $0.aiLevel = Array(NewGameForm.aiLevels)[index] } }
        sideRow.onChange = { [weak self] index in self?.edit { $0.color = SideChoice.allCases[index] } }
        ratedRow.onChange = { [weak self] index in self?.edit { $0.rated = index == 1 } }
        playerField.onChange = { [weak self] text in self?.edit { $0.username = text } }
        playerField.onReturn = { [weak self] in self?.begin() }
        playerField.onEscape = { [weak self] in self?.onClose?() }
        playerField.onTab = { [weak self] delta in self?.moveFocus(by: delta) }
        positionField.onChange = { [weak self] text in self?.edit { $0.startFEN = text } }
        positionField.onReturn = { [weak self] in self?.begin() }
        positionField.onEscape = { [weak self] in self?.onClose?() }
        positionField.onTab = { [weak self] delta in self?.moveFocus(by: delta) }
        cancel.onPress = { [weak self] in self?.onClose?() }
        start.onPress = { [weak self] in self?.begin() }
    }

    func edit(_ change: (inout NewGameForm) -> Void) {
        change(&state.form)
        pendingConfirmation = nil
        message = nil
        syncRows()
        relayout()
    }

    private func refreshState() {
        state.isSignedIn = model.isSignedIn
        state.waitingWords = Self.waitingWords(model.session)
        state.gamesInProgress = Self.gamesInProgress(model)
        syncRows()
        relayout()
        askEngineRefusal()
    }

    func setEngineRefusal(_ words: String?) {
        guard state.engineRefusal != words else { return }
        state.engineRefusal = words
        syncRows()
        relayout()
    }

    private func syncRows() {
        let form = state.form
        kindRow.segments = NewGameKind.allCases.map {
            Segment(Self.shortTitle($0), spoken: $0.title, isOn: state.isOn($0))
        }
        kindRow.selected = NewGameKind.allCases.firstIndex(of: form.kind) ?? 0
        daysRow.segments = NewGameForm.allowedDays.map { Segment(String($0), spoken: "\($0) days") }
        daysRow.selected = NewGameForm.allowedDays.firstIndex(of: form.days) ?? 0
        minutesRow.segments = NewGameFormState.minutes.map { Segment(Self.text($0), spoken: "\(Self.text($0)) minutes") }
        minutesRow.selected = NewGameFormState.minutes.firstIndex(of: form.minutes) ?? 0
        incrementRow.segments = NewGameFormState.increments.map { Segment(String($0), spoken: "\($0) seconds") }
        incrementRow.selected = NewGameFormState.increments.firstIndex(of: form.increment) ?? 0
        clockRow.selected = form.timeMode == .correspondence ? 0 : 1
        let levels = Array(NewGameForm.aiLevels)
        levelRow.segments = levels.map { Segment(String($0), spoken: "Level \($0)") }
        levelRow.selected = levels.firstIndex(of: form.aiLevel) ?? 0
        let levelLabel = form.kind == .engine ? "Engine level" : "Lichess AI level"
        if levelRow.label != levelLabel { levelRow.label = levelLabel }
        sideRow.selected = SideChoice.allCases.firstIndex(of: form.color) ?? 0
        ratedRow.selected = form.rated ? 1 : 0
        if playerField.text != form.username { playerField.text = form.username }
        if positionField.text != form.startFEN { positionField.text = form.startFEN }
        start.title = state.needsSignIn ? "Sign in with Lichess" : pendingConfirmation == nil ? "Start" : "Start anyway"
        start.isOn = (state.canStart || state.needsSignIn) && !isStarting
    }

    /// The rail's words for a session that can offer no sign-in now.
    static func waitingWords(_ session: SessionState) -> String? {
        switch session {
        case .signingIn: "Finish in the Lichess window."
        case .unreachable: "Bedford could not reach Lichess. Check the connection, then try again."
        case .signedOut, .signedIn: nil
        }
    }

    static func gamesInProgress(_ model: AppModel) -> Int {
        model.rows.filter { $0.kind == .game && !$0.isEnded }.count
    }

    static func shortTitle(_ kind: NewGameKind) -> String {
        switch kind {
        case .correspondence: "Correspondence"
        case .realTime: "Real time"
        case .namedPlayer: "Player"
        case .ai: "Lichess AI"
        case .onThisMac: "On this Mac"
        case .engine: "Engine"
        }
    }

    static func text(_ minutes: Double) -> String {
        minutes == minutes.rounded() ? String(Int(minutes)) : String(minutes)
    }

    // MARK: Starting

    func begin() {
        guard !isStarting else { return }
        if state.needsSignIn {
            onClose?()
            Task { [model] in await model.signIn() }
            return
        }
        if let words = state.refusal {
            message = words
            relayout()
            return
        }
        isStarting = true
        syncRows()
        let form = state.form
        let confirmed = pendingConfirmation != nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await model.startNewGame(form, confirmingSeekLimit: confirmed)
            isStarting = false
            switch outcome {
            case .started:
                model.chooseThemeForNextGame(themeRow.theme)
                if case .game(let id) = model.surface { model.claimPendingTheme(newIDs: [id]) }
                onClose?()
            case .refused(let words), .failed(let words):
                message = words
                pendingConfirmation = nil
            case .needsConfirmation(let words):
                message = words
                pendingConfirmation = words
            }
            syncRows()
            relayout()
        }
    }

    override func keyDown(with event: NSEvent) {
        // A choice row has nothing to submit, so Return goes to the next stop. Only a text field or Start begins.
        if event.keyCode == 36 || event.keyCode == 76 {
            moveFocus(by: 1)
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: Layout

    func place(in host: CGSize) {
        let width = max(0, min(OverlayMetrics.formWidth, host.width - 2 * Metrics.inset))
        let height = contentHeight(width: width, placing: false)
        frame = CGRect(
            x: ((host.width - width) / 2).rounded(), y: (host.height * OverlayMetrics.paletteTop).rounded(), width: width,
            height: height)
        relayout()
    }

    private func relayout() {
        guard bounds.width > 0 else { return }
        let height = contentHeight(width: bounds.width, placing: true)
        if abs(height - frame.height) > 0.5 { setFrameSize(NSSize(width: frame.width, height: height)) }
        needsLayout = true
        needsDisplay = true
        setAccessibilityValue(message ?? state.refusal)
    }

    private func contentHeight(width: CGFloat, placing: Bool) -> CGFloat {
        let pad = Metrics.padding
        let inner = width - 2 * pad
        var y = pad
        var items: [DrawnText] = []
        var visible: Set<ObjectIdentifier> = []
        let form = state.form

        func line(_ text: String, role: OverlayRole, color: ColorToken? = nil) {
            let height = ink.wrappedHeight(text, role: role, width: inner)
            items.append(DrawnText(text: text, role: role, rect: CGRect(x: pad, y: y, width: inner, height: height), color: color, wraps: true))
            y += height
        }
        func block(_ label: String, _ view: NSView, reason: String? = nil) {
            items.append(
                DrawnText(
                    text: label, role: OverlayRoles.labelDim,
                    rect: CGRect(x: pad, y: y, width: inner, height: OverlayFonts.lineHeight(OverlayRoles.label))))
            y += OverlayFonts.lineHeight(OverlayRoles.label) + OverlayMetrics.labelGap
            view.frame = CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.controlHeight)
            visible.insert(ObjectIdentifier(view))
            y += OverlayMetrics.controlHeight
            if let reason {
                y += OverlayMetrics.labelGap
                line(reason, role: OverlayRoles.body, color: .text)
            }
            y += OverlayMetrics.sectionGap
        }
        func reason(for field: NewGameField) -> String? { state.refusalField == field ? state.refusal : nil }
        func clock(_ why: String?) {
            block("Clock", clockRow)
            switch state.form.timeMode {
            case .correspondence: block("Days per move", daysRow, reason: why)
            case .realTime:
                block("Minutes each", minutesRow)
                block("Increment, seconds a move", incrementRow, reason: why)
            }
        }

        items.append(
            DrawnText(
                text: "New game", role: OverlayRoles.display,
                rect: CGRect(x: pad, y: y, width: inner, height: OverlayMetrics.paletteHeader)))
        y += OverlayMetrics.paletteHeader + OverlayMetrics.sectionGap

        block("Kind", kindRow, reason: reason(for: .kind))
        y -= OverlayMetrics.sectionGap - OverlayMetrics.labelGap
        line(state.summary, role: OverlayRoles.labelDim)
        if let words = engineClosedLine { line(words, role: OverlayRoles.labelDim) }
        y += OverlayMetrics.sectionGap

        switch form.kind {
        case .correspondence:
            block("Days per move", daysRow, reason: reason(for: .time))
        case .realTime:
            block("Minutes each", minutesRow)
            block("Increment, seconds a move", incrementRow, reason: reason(for: .time))
        case .namedPlayer:
            block("Player", playerField, reason: reason(for: .player))
            clock(reason(for: .time))
        case .ai:
            block("Level, 1 is gentlest and 8 is strongest", levelRow)
            clock(reason(for: .time))
        case .onThisMac:
            block("Start position, optional", positionField, reason: reason(for: .position))
        case .engine:
            block("Level, 1 is gentlest and 8 is strongest", levelRow)
        }
        block("Your color", sideRow)
        if state.offersRated { block("Mode", ratedRow) }
        block("Board theme", themeRow)

        if let message, message != state.refusal {
            line(message, role: OverlayRoles.body, color: .text)
            y += OverlayMetrics.sectionGap
        }

        let buttonHeight = OverlayMetrics.controlHeight
        let buttonWidth = (inner - OverlayMetrics.columnGap) / 4
        start.frame = CGRect(x: pad + inner - buttonWidth, y: y, width: buttonWidth, height: buttonHeight)
        cancel.frame = CGRect(x: start.frame.minX - OverlayMetrics.columnGap - buttonWidth, y: y, width: buttonWidth, height: buttonHeight)
        visible.insert(ObjectIdentifier(start))
        visible.insert(ObjectIdentifier(cancel))
        items.append(
            DrawnText(
                text: "Return moves on. Escape closes.", role: OverlayRoles.label,
                rect: CGRect(x: pad, y: y, width: cancel.frame.minX - pad, height: buttonHeight)))
        y += buttonHeight + pad

        if placing {
            drawn = items
            for view in controls { view.isHidden = !visible.contains(ObjectIdentifier(view)) }
        }
        return y
    }
}
