import CoreGraphics
import Design
import Foundation

/// How the sidebar's height is shared between the list and Moves. It reads the span and the choice and nothing else, so
/// the line between the two does not travel as a game grows.
enum MovesRule {
    static let share: CGFloat = 0.45
    static let floorHeight: CGFloat = 200
    /// The line alone: the hairline and the label.
    static let lineHeight: CGFloat = RailMetrics.headerHeight
    /// Under this span Moves drawn at its floor would leave the list fewer than two rows.
    static let leastSpan: CGFloat = floorHeight + 2 * RailMetrics.rowPitch
    /// The account line with no notes under it.
    static let accountLine: CGFloat = RailMetrics.footPad * 2 + RailMetrics.footLine
    /// From the card's top edge to the top of the list.
    static let listTop: CGFloat =
        RailMetrics.padding + RailMetrics.actionRow + 2 * RailMetrics.routesGap + 4 * RailMetrics.routeRow
        + 3 * RailMetrics.routeGap + RailMetrics.activeHeader
    /// The shortest card whose span reaches `leastSpan`. The window's smallest height comes from it, so no window a
    /// player can make is too short for Moves.
    static let leastCardHeight: CGFloat = listTop + leastSpan + accountLine + Metrics.Plate.height.rounded(.up)

    static func shows(span: CGFloat, choice: MovesChoice) -> Bool {
        choice == .shown && span >= leastSpan
    }

    /// Moves' whole height, line included, or nil when it is absent.
    static func height(span: CGFloat, choice: MovesChoice) -> CGFloat? {
        switch choice {
        case .absent: nil
        case .hidden: lineHeight
        case .shown: shows(span: span, choice: choice) ? max(floorHeight, (span * share).rounded(.down)) : lineHeight
        }
    }
}

/// Where everything in the rail sits, counted from the card's top left with y down. It reads the content and the
/// width and draws nothing, so a test can check the sizes without a window.
@MainActor
struct RailGeometry {
    enum Part: Hashable {
        case lead(String)
        case header(String)
        case row(RailItem)
        case messageTitle(String)
        case messageNote(String)
        case messageAction(RailAction, String)
    }

    struct Entry: Hashable {
        var part: Part
        /// In the list's own coordinates, from the top of the content.
        var frame: CGRect
        var lines = 1
    }

    var size: CGSize
    var newGame: CGRect
    /// The four routes, in the order Games, Puzzles, Journeys, Watch.
    var switchFrame: CGRect
    var gamesSegment: CGRect
    var watchSegment: CGRect
    var puzzlesSegment: CGRect
    var journeysSegment: CGRect
    var routesRule: CGRect
    var activeHeader: CGRect
    var clip: CGRect
    /// The foot of the card, which the wordmark's plate fills.
    var plate: CGRect
    /// The account name, the connection mark and the notes, directly above the plate.
    var account: CGRect
    var accountNotes: [(text: String, frame: CGRect, lines: Int)]
    /// From the top of the list to where the hairline over the account line stands with no notes. Moves' share is cut
    /// from it, so a notice takes its room from the list and Moves keeps its height.
    var span: CGFloat
    /// Moves, hairline and line included, between the list and the account line. Nil when no game is open.
    var moves: CGRect?
    /// Moves' first line, a button, under its hairline.
    var movesLine: CGRect?
    /// What lies under the line while Moves is drawn shown: the move list and the foot.
    var movesBody: CGRect?
    var entries: [Entry] = []
    var contentHeight: CGFloat = 0

    /// True while Moves is drawn with its list and foot.
    var movesShown: Bool { movesBody != nil }

    var maxScroll: CGFloat { max(0, contentHeight - clip.height) }

    /// A row's frame inside the card, for a given scroll.
    func rowFrame(_ id: String, scroll: CGFloat) -> CGRect? {
        for entry in entries {
            if case .row(let item) = entry.part, item.id == id {
                return entry.frame.offsetBy(dx: 0, dy: clip.minY - scroll)
            }
        }
        return nil
    }

    init(size: CGSize, content: RailContent, scale: CGFloat = 2) {
        self.size = size
        let width = size.width
        let rowWidth = width - 2 * RailMetrics.rowInset
        let textWidth = width - 2 * RailMetrics.padding
        newGame = CGRect(
            x: RailMetrics.rowInset, y: RailMetrics.padding, width: rowWidth, height: RailMetrics.actionRow)
        let pitch = RailMetrics.routeRow + RailMetrics.routeGap
        gamesSegment = CGRect(
            x: RailMetrics.rowInset, y: newGame.maxY + RailMetrics.routesGap, width: rowWidth, height: RailMetrics.routeRow)
        puzzlesSegment = gamesSegment.offsetBy(dx: 0, dy: pitch)
        journeysSegment = gamesSegment.offsetBy(dx: 0, dy: 2 * pitch)
        watchSegment = gamesSegment.offsetBy(dx: 0, dy: 3 * pitch)
        switchFrame = gamesSegment.union(watchSegment)
        routesRule = CGRect(x: RailMetrics.rowInset, y: switchFrame.maxY + RailMetrics.routesGap / 2, width: rowWidth, height: RailMetrics.hairline)
        activeHeader = CGRect(
            x: RailMetrics.padding, y: switchFrame.maxY + RailMetrics.routesGap, width: textWidth, height: RailMetrics.activeHeader)

        let counted = content.foot.notes.map { ($0, RailFonts.lines($0, font: RailFonts.label, width: textWidth)) }
        let noteHeight = counted.reduce(CGFloat(0)) { $0 + RailMetrics.noteLine * CGFloat($1.1) }
        let accountHeight = RailMetrics.footPad * 2 + RailMetrics.footLine + (counted.isEmpty ? 0 : 4 + noteHeight)
        plate = WordmarkPlate.rect(in: size, scale: scale)
        account = CGRect(x: 0, y: plate.minY - accountHeight, width: width, height: accountHeight)
        var y = account.minY + RailMetrics.footPad + RailMetrics.footLine + 4
        accountNotes = counted.map { text, lines in
            let height = RailMetrics.noteLine * CGFloat(lines)
            defer { y += height }
            return (text, CGRect(x: RailMetrics.padding, y: y, width: textWidth, height: height), lines)
        }
        let top = activeHeader.maxY
        span = max(0, plate.minY - MovesRule.accountLine - top)
        let accountTop = account.minY
        let movesHeight = MovesRule.height(span: span, choice: content.moves).map { min($0, max(0, accountTop - top)) }
        let listBottom = accountTop - (movesHeight ?? 0)
        clip = CGRect(x: 0, y: top, width: width, height: max(0, listBottom - top))
        if let movesHeight {
            let block = CGRect(x: 0, y: listBottom, width: width, height: movesHeight)
            moves = block
            movesLine = CGRect(
                x: RailMetrics.rowInset, y: block.minY + RailMetrics.hairline, width: rowWidth,
                height: MovesRule.lineHeight - RailMetrics.hairline)
            if MovesRule.shows(span: span, choice: content.moves) {
                movesBody = CGRect(x: 0, y: block.minY + MovesRule.lineHeight, width: width, height: movesHeight - MovesRule.lineHeight)
            }
        }

        var y2: CGFloat = 0
        func add(_ part: Part, height: CGFloat, x: CGFloat = RailMetrics.rowInset, width: CGFloat? = nil, lines: Int = 1) {
            entries.append(Entry(part: part, frame: CGRect(x: x, y: y2, width: width ?? rowWidth, height: height), lines: lines))
        }
        switch content.body {
        case .sections(let sections, let lead):
            if let lead {
                let lines = RailFonts.lines(lead, font: RailFonts.name, width: textWidth)
                let height = RailMetrics.noteLine * CGFloat(lines) + 4
                add(.lead(lead), height: height, x: RailMetrics.padding, width: textWidth, lines: lines)
                y2 += height + RailMetrics.groupGap
            }
            for (index, section) in sections.enumerated() {
                if index > 0 { y2 += RailMetrics.groupGap }
                add(.header(section.title), height: RailMetrics.headerHeight, x: RailMetrics.padding, width: textWidth)
                y2 += RailMetrics.headerHeight
                for item in section.items {
                    let height = RailMetrics.rowHeight + (item.hasButtons ? RailMetrics.challengeExtra : 0)
                        + (content.armed == item.id ? RailMetrics.armedExtra : 0)
                    add(.row(item), height: height)
                    y2 += height + (RailMetrics.rowPitch - RailMetrics.rowHeight)
                }
            }
            if let tail = content.tail {
                y2 += RailMetrics.groupGap
                add(.messageAction(tail.action, tail.title), height: RailMetrics.actionRow)
                y2 += RailMetrics.actionRow + RailMetrics.groupGap
            }
        case .message(let message):
            let titleLines = RailFonts.lines(message.title, font: RailFonts.name, width: textWidth)
            let titleHeight = RailMetrics.noteLine * CGFloat(titleLines) + 4
            add(.messageTitle(message.title), height: titleHeight, x: RailMetrics.padding, width: textWidth, lines: titleLines)
            y2 += titleHeight
            if let note = message.note {
                y2 += RailMetrics.messageGap
                let lines = RailFonts.lines(note, font: RailFonts.name, width: textWidth)
                let height = RailFonts.name.pointSize * 1.4 * CGFloat(lines)
                add(.messageNote(note), height: height.rounded(.up), x: RailMetrics.padding, width: textWidth, lines: lines)
                y2 += height.rounded(.up)
            }
            for (index, action) in message.actions.enumerated() {
                y2 += index == 0 ? RailMetrics.messageGap * 2 : RailMetrics.messageGap
                add(.messageAction(action.action, action.title), height: RailMetrics.actionRow)
                y2 += RailMetrics.actionRow
            }
        }
        contentHeight = y2
    }

    /// The two answer buttons of a challenge row, in the row's own coordinates.
    static func answerButtons(width: CGFloat, armed: Bool = false) -> (accept: CGRect, decline: CGRect) {
        let x = RailMetrics.padding - RailMetrics.rowInset
        let y = RailMetrics.rowHeight + 2 + (armed ? RailMetrics.armedExtra : 0)
        let accept = RailFonts.width("Accept", font: RailFonts.name) + RailMetrics.buttonPad
        let decline = RailFonts.width("Decline", font: RailFonts.name) + RailMetrics.buttonPad
        let first = CGRect(x: x, y: y, width: accept, height: RailMetrics.buttonHeight)
        let second = CGRect(x: first.maxX + RailMetrics.buttonGap, y: y, width: decline, height: RailMetrics.buttonHeight)
        return (first, second)
    }
}
