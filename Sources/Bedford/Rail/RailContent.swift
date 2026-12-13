import Design
import Foundation
import Rules

/// What a click on a part of the rail or the overview does.
enum RailAction: Hashable, Sendable {
    case signIn, newGame, tryAgain, showWatch, allGames, nextPuzzle, allFinished
}

/// Where the pointer, the keys and the screen reader can land in the rail.
enum RailTarget: Hashable, Sendable {
    case newGame
    case segment(RailView)
    case row(String)
    case accept(String)
    case decline(String)
    case withdraw(String)
    case action(RailAction)
    case moves
}

/// How the player reaches a row. A game Bedford cannot play opens in the browser.
enum RailOpens: Hashable, Sendable {
    case game, review, watch, browser, none
    case puzzle
    case journey, journeyStep, journeyReview
}

/// One row of the rail, or one caption of the overview, in the words and marks it draws.
struct RailItem: Identifiable, Hashable, Sendable {
    var id: String
    var kind: RowKind
    var mark: StateMark?
    var title: String
    /// The row's shortcut, Cmd-1 to Cmd-9.
    var number: Int?
    var secondLine: String
    /// The time left alone, for the overview's caption. Nil when no clock runs.
    var timeLeft: String?
    var isActive: Bool
    var isDimmed: Bool
    var isFinished: Bool
    var opens: RailOpens
    var speech: String
    var position: Position?
    var lastMove: Move?
    var side: Side

    var canAnswer: Bool { kind == .challenge }
    /// A seek held open on this Mac, which the row can withdraw.
    var canWithdraw = false
    var theme: BoardTheme = .green
}

struct RailSection: Hashable, Sendable {
    var title: String
    var items: [RailItem]
}

struct RailMessage: Hashable, Sendable {
    var title: String
    var note: String?
    var actions: [(action: RailAction, title: String)]
    /// One fainter line under the note, for the overview only.
    var hint: String?

    static func == (lhs: RailMessage, rhs: RailMessage) -> Bool {
        lhs.title == rhs.title && lhs.note == rhs.note && lhs.hint == rhs.hint && lhs.actions.map(\.action) == rhs.actions.map(\.action)
            && lhs.actions.map(\.title) == rhs.actions.map(\.title)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(title)
        hasher.combine(note)
    }
}

/// The foot of the rail: the account, the connection mark, and what the list's age has to say.
struct RailFoot: Hashable, Sendable {
    var name: String
    var mark: StateMark
    var notes: [String]
}

/// Whether the sidebar carries Moves: absent with no game open, otherwise as the player chose.
enum MovesChoice: Hashable, Sendable {
    case absent, shown, hidden
}

struct RailContent: Hashable, Sendable {
    enum Body: Hashable, Sendable {
        case sections([RailSection], lead: String?)
        case message(RailMessage)
    }

    var view: RailView
    var body: Body
    var foot: RailFoot
    var newGameKey: String?
    var moves = MovesChoice.absent
    var movesKey: String?
    /// One action row after the last group. Watch uses it for All games.
    var tail: RailTail?
    /// The challenge a first Return has armed. The panel sets it, as the list holds no such state.
    var armed: String?

    var items: [RailItem] {
        if case .sections(let sections, _) = body { return sections.flatMap(\.items) }
        return []
    }
}

/// The spoken form of a time left, for the screen reader.
enum RailSpeech {
    static func duration(_ remaining: Duration, realTime: Bool) -> String {
        let total = max(0, Int(remaining.components.seconds))
        func unit(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }
        let days = total / 86_400, hours = (total % 86_400) / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        var parts: [String] = []
        if realTime {
            if hours > 0 { parts.append(unit(hours, "hour")) }
            if hours > 0 || minutes > 0 { parts.append(unit(minutes, "minute")) }
            if hours == 0 { parts.append(unit(seconds, "second")) }
            return parts.joined(separator: " ")
        }
        if days > 0 { parts.append(unit(days, "day")); if hours > 0 { parts.append(unit(hours, "hour")) } }
        else if hours > 0 { parts.append(unit(hours, "hour")); if minutes > 0 { parts.append(unit(minutes, "minute")) } }
        else if minutes > 0 { parts.append(unit(minutes, "minute")) }
        else { parts.append(unit(seconds, "second")) }
        return parts.joined(separator: " ")
    }

    /// The opponent, whose move it is and the time left.
    static func label(_ row: GameRow, now: ContinuousClock.Instant) -> String {
        var parts = [row.opponent]
        switch row.kind {
        case .challenge: parts.append("challenge, " + row.words.replacingOccurrences(of: "challenge · ", with: "").replacingOccurrences(of: " · ", with: ", "))
        case .seek: parts.append("waiting for an answer")
        case .finished: parts.append("finished, " + row.words.replacingOccurrences(of: " · ", with: ", "))
        case .game:
            if row.isEnded { parts.append("finished, " + row.words.replacingOccurrences(of: " · ", with: ", ")) }
            else if !row.isPlayable { parts.append("open on lichess.org") }
            else {
                parts.append(row.isYourMove ? "your move" : "their move")
                if let deadline = row.deadline {
                    parts.append(duration(max(.zero, now.duration(to: deadline)), realTime: row.isRealTime) + " left")
                }
            }
        }
        return parts.joined(separator: ", ")
    }
}

/// Builds what the rail and the overview draw from the model's values. It decides no state of its own.
@MainActor
enum RailBuilder {
    static func items(_ model: AppModel, now: ContinuousClock.Instant) -> [RailItem] {
        var counted = 0
        let active: String? = {
            switch model.surface {
            case .game(let id), .review(let id), .watch(let id), .puzzle(let id): id
            case .overview: nil
            }
        }()
        return model.rows.map { row in
            var number: Int?
            if row.opensInApp {
                counted += 1
                if counted <= 9 { number = counted }
            }
            let opens: RailOpens = switch row.kind {
            case .game: row.isPlayable ? .game : .browser
            case .finished: .review
            case .challenge, .seek: .none
            }
            var item = RailItem(
                id: row.id, kind: row.kind, mark: row.mark, title: row.opponent, number: number,
                secondLine: secondLine(row, at: now), timeLeft: row.timeLeft(at: now),
                isActive: row.id == active, isDimmed: row.kind == .game && !row.isPlayable,
                isFinished: row.isEnded || row.kind == .finished, opens: opens,
                speech: RailSpeech.label(row, now: now), position: row.position, lastMove: row.lastMove, side: row.side)
            item.canWithdraw = row.kind == .seek && model.canWithdraw(row.id)
            return item
        }
    }

    /// The row's second line. A challenge and a seek sit under a group that already says so, so the line keeps the terms.
    static func secondLine(_ row: GameRow, at now: ContinuousClock.Instant) -> String {
        let line = row.secondLine(at: now)
        switch row.kind {
        case .challenge: return line.replacingOccurrences(of: "challenge · ", with: "")
        case .seek: return line.replacingOccurrences(of: "waiting for an answer · ", with: "")
        case .game, .finished: return line
        }
    }

    /// A library title as the PGN writes it, "Surname, Forename v Surname, Forename", cut to the surnames so it fits a row.
    static func surnames(_ title: String) -> String {
        title.components(separatedBy: " v ").map(surname).joined(separator: " v ")
    }

    /// "Surname, Forename" gives the surname. A name with no comma stands as it is, or gives its last word when long.
    private static func surname(_ name: String) -> String {
        if let comma = name.firstIndex(of: ",") { return name[..<comma].trimmingCharacters(in: .whitespaces) }
        let words = name.split(separator: " ")
        return name.count > 14 && words.count > 1 ? String(words[words.count - 1]) : name
    }

    static func libraryItems(_ model: AppModel) -> [(era: String, item: RailItem)] {
        let active: String? = { if case .watch(let id) = model.surface { return id } else { return nil } }()
        return model.library.map { game in
            let year = game.year.map(String.init) ?? "Undated"
            let second = game.hasClocks ? year + " · clock times" : year
            let item = RailItem(
                id: game.id, kind: .finished, mark: nil, title: surnames(game.title), number: nil, secondLine: second,
                timeLeft: game.year.map(String.init), isActive: game.id == active, isDimmed: false, isFinished: false,
                opens: .watch, speech: game.title + ", " + second, position: game.finalPosition, lastMove: game.lastMove,
                side: .white)
            return (game.era, item)
        }
    }

    /// The sidebar's Active games: every group but Finished, whatever page is showing.
    static func activeSections(_ model: AppModel, now: ContinuousClock.Instant) -> [RailSection] {
        let all = items(model, now: now)
        return RowGroup.allCases.filter { $0 != .finished }.compactMap { group in
            let rows = model.rows.enumerated().filter { $0.element.group == group }.map { all[$0.offset] }
            return rows.isEmpty ? nil : RailSection(title: group.title, items: rows)
        }
    }

    static func sections(_ model: AppModel, now: ContinuousClock.Instant) -> [RailSection] {
        if model.railView == .puzzles { return [puzzleSection(model)] }
        if model.railView == .watch {
            if let shelved = shelfSections(model) { return shelved }
            var order: [String] = []
            var byEra: [String: [RailItem]] = [:]
            for (era, item) in libraryItems(model) {
                if byEra[era] == nil { order.append(era) }
                byEra[era, default: []].append(item)
            }
            return order.map { RailSection(title: $0, items: byEra[$0] ?? []) }
        }
        let all = items(model, now: now)
        return RowGroup.allCases.compactMap { group in
            let rows = model.rows.enumerated().filter { $0.element.group == group }.map { all[$0.offset] }
            return rows.isEmpty ? nil : RailSection(title: group.title, items: rows)
        }
    }

    /// The one line and the actions a list shows when it has no rows to show. `overview` adds what the main area needs.
    static func message(_ model: AppModel, overview: Bool) -> RailMessage? {
        if model.railView == .watch {
            return model.library.isEmpty ? RailMessage(title: "No games in the library", note: nil, actions: []) : nil
        }
        switch model.session {
        case .signedOut(let notice):
            // The overview's own message adds Watch. The rail always carries Sign in (spec/02).
            var actions: [(action: RailAction, title: String)] = [(.signIn, "Sign in with Lichess")]
            if overview { actions.append((.showWatch, "Watch")) }
            return RailMessage(title: "Signed out", note: notice ?? "Sign in to see your games.", actions: actions)
        case .signingIn:
            return RailMessage(title: "Signing in", note: "Finish in the Lichess window.", actions: [])
        case .unreachable:
            return RailMessage(
                title: "Lichess is not answering", note: "Bedford could not reach Lichess. Check the connection, then try again.",
                actions: [(.tryAgain, "Try again")])
        case .signedIn:
            let inProgress = model.rows.contains { $0.kind == .game }
            if overview { return inProgress ? nil : RailMessage.noGames }
            return model.rows.isEmpty ? RailMessage(title: "No games in progress", note: nil, actions: []) : nil
        }
    }

    static func foot(_ model: AppModel, now: ContinuousClock.Instant) -> RailFoot {
        var foot = accountFoot(model, now: now)
        // Words shown in the status line already are not said twice.
        if let words = model.fileNotice ?? model.notice, words != model.reviewNotice { foot.notes.append(words) }
        return foot
    }

    private static func accountFoot(_ model: AppModel, now: ContinuousClock.Instant) -> RailFoot {
        switch model.session {
        case .signedOut: return RailFoot(name: "Signed out", mark: .dash, notes: [])
        case .signingIn: return RailFoot(name: "Signing in", mark: .dash, notes: [])
        case .unreachable:
            return RailFoot(name: "Offline", mark: .ring, notes: [model.listStatus.foot(at: now)])
        case .signedIn:
            var notes: [String] = []
            let status = model.listStatus
            if status.isStale(at: now) { notes.append(status.foot(at: now)) }
            if let limit = status.limitNote { notes.append(limit) }
            return RailFoot(
                name: model.accountLabel ?? "Signed in", mark: status.isStale(at: now) ? .ring : .smallDot, notes: notes)
        }
    }

    static func content(_ model: AppModel, now: ContinuousClock.Instant) -> RailContent {
        let foot = foot(model, now: now)
        let key = CommandID.newGame.shortcut?.display
        let sections = activeSections(model, now: now)
        if sections.isEmpty, model.isSignedIn == false || model.rows.isEmpty, let message = gamesMessage(model) {
            return RailContent(view: model.railView, body: .message(message), foot: foot, newGameKey: key)
        }
        let lead = sections.isEmpty ? "No games in progress" : nil
        return RailContent(view: model.railView, body: .sections(sections, lead: lead), foot: foot, newGameKey: key)
    }

    /// The games list's own message, whatever page is showing.
    static func gamesMessage(_ model: AppModel) -> RailMessage? {
        switch model.session {
        case .signedOut(let notice):
            return RailMessage(title: "Signed out", note: notice ?? "Sign in to see your games.", actions: [])
        case .signingIn:
            return RailMessage(title: "Signing in", note: "Finish in the Lichess window.", actions: [])
        case .unreachable:
            return RailMessage(
                title: "Lichess is not answering", note: "Bedford could not reach Lichess. Check the connection, then try again.",
                actions: [(.tryAgain, "Try again")])
        case .signedIn:
            return model.rows.isEmpty ? RailMessage(title: "No games in progress", note: nil, actions: []) : nil
        }
    }
}

/// What opening an item does, for the rail and the overview alike.
@MainActor
enum RailOpen {
    /// Starts the open and returns it, or nil when the item opens nothing in the app.
    static func run(_ item: RailItem, model: AppModel, openURL: (URL) -> Void) -> Task<Void, Never>? {
        switch item.opens {
        case .game, .review:
            guard let row = model.rows.first(where: { $0.id == item.id }) else { return nil }
            return Task { @MainActor in _ = await model.openRow(row) }
        case .watch:
            return Task { @MainActor in _ = await model.openWatch(id: item.id) }
        case .browser:
            if let url = URL(string: "https://lichess.org/" + item.id) { openURL(url) }
            return nil
        case .puzzle:
            // A puzzle already on the board is the one Continue names, so the row leaves it be.
            if RailBuilder.puzzleInProgress(model) { return nil }
            return Task { @MainActor in _ = await model.openNextPuzzle() }
        case .journey:
            let id = String(item.id.dropFirst("journey:".count))
            return Task { @MainActor in await model.showJourneys(focus: id) }
        case .journeyStep:
            let parts = item.id.split(separator: ":")
            guard parts.count == 3, let index = Int(parts[2]) else { return nil }
            return Task { @MainActor in await model.openStep(journey: String(parts[1]), index: index) }
        case .journeyReview:
            return Task { @MainActor in await model.openReview() }
        case .none:
            return nil
        }
    }
}
