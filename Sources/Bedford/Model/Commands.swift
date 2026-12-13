import Foundation

public struct KeyModifiers: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1)
    public static let shift = KeyModifiers(rawValue: 2)
    public static let option = KeyModifiers(rawValue: 4)
    public static let control = KeyModifiers(rawValue: 8)
}

/// A key as the menus and the palette name it. `key` is a character, or one of
/// return, escape, space, left, right, up, down.
public struct Shortcut: Sendable, Hashable {
    public var key: String
    public var modifiers: KeyModifiers

    public init(_ key: String, _ modifiers: KeyModifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    static let named: Set<String> = ["return", "escape", "space", "left", "right", "up", "down"]

    /// A letter or a digit with no modifier would take the characters that typing a move needs.
    public var isBareCharacter: Bool {
        modifiers.isEmpty && !Self.named.contains(key) && key.count == 1 && key.first.map { $0.isLetter || $0.isNumber } == true
    }

    public var display: String {
        var text = ""
        if modifiers.contains(.control) { text += "Ctrl-" }
        if modifiers.contains(.option) { text += "Option-" }
        if modifiers.contains(.shift) { text += "Shift-" }
        if modifiers.contains(.command) { text += "Cmd-" }
        let name: String
        switch key {
        case ",": name = "comma"
        case "return", "escape", "space", "left", "right", "up", "down": name = key.capitalized
        default: name = key.uppercased()
        }
        return text + name
    }
}

public enum CommandID: String, Sendable, Hashable, CaseIterable {
    case newGame, palette, settings, readList, openOverview, nextGame, previousGame
    case openRow1, openRow2, openRow3, openRow4, openRow5, openRow6, openRow7, openRow8, openRow9
    case focus, toggleRail, toggleRecord, flipBoard, toggleSound, nextBoardTheme, nextView, previousView
    case stepBack, stepForward, stepToStart, stepToEnd
    case sendMove, takeBackMove, playPause, evaluate, stopEvaluation
    case offerDraw, askTakeback, resign, abort
    case signIn, signOut
    case openFile
    case nextPuzzle, puzzleAnswer
    case tryLine
    case chat, gameNote, claimWin, claimDraw
    case copyPGN, copyFEN, aboutOpponent
    case findGame
    case analyseGame, nextMarked, previousMarked
    case keepGame, findFamousGame, copyGame
    case showGames, showWatch, showPuzzles, showJourneys
    case journeysLevel
}

/// One command, for the menus and the palette to read. `perform` runs it through `AppModel.run`.
public struct AppCommand: Sendable, Hashable, Identifiable {
    public var id: CommandID
    public var title: String
    public var shortcut: Shortcut?
    public var isAvailable: Bool
}

extension CommandID {
    var title: String {
        switch self {
        case .newGame: "New game"
        case .palette: "Command palette"
        case .settings: "Settings"
        case .readList: "Read the list again"
        case .openOverview: "Show all games"
        case .nextGame: "Next game that needs a move"
        case .previousGame: "Previous game that needs a move"
        case .openRow1: "Open game 1"
        case .openRow2: "Open game 2"
        case .openRow3: "Open game 3"
        case .openRow4: "Open game 4"
        case .openRow5: "Open game 5"
        case .openRow6: "Open game 6"
        case .openRow7: "Open game 7"
        case .openRow8: "Open game 8"
        case .openRow9: "Open game 9"
        case .focus: "Focus Mode"
        case .toggleRail: "Hide or show the sidebar"
        case .toggleRecord: "Hide or show Moves"
        case .flipBoard: "Turn the board round"
        case .nextBoardTheme: "Next board theme"
        case .nextView: "Next view"
        case .previousView: "Previous view"
        case .toggleSound: "Sound on or off"
        case .stepBack: "Step back"
        case .stepForward: "Step forward"
        case .stepToStart: "Go to the start"
        case .stepToEnd: "Go to the end"
        case .sendMove: "Send move"
        case .takeBackMove: "Take back the placed move"
        case .playPause: "Play or pause"
        case .evaluate: "Evaluate this position"
        case .stopEvaluation: "Stop the evaluation"
        case .offerDraw: "Offer a draw"
        case .askTakeback: "Ask for a takeback"
        case .resign: "Resign"
        case .abort: "Abort the game"
        case .signIn: "Sign in with Lichess"
        case .signOut: "Sign out"
        case .openFile: "Open a PGN file"
        case .nextPuzzle: "Next puzzle"
        case .puzzleAnswer: "Show the answer"
        case .tryLine: "Make beta moves"
        case .chat: "Chat"
        case .gameNote: "Note for this game"
        case .claimWin: "Claim win"
        case .claimDraw: "Claim draw"
        case .copyPGN: "Copy PGN"
        case .copyFEN: "Copy FEN"
        case .aboutOpponent: "About the opponent"
        case .findGame: "Find a game"
        case .analyseGame: "Analyse the game"
        case .nextMarked: "Next mistake"
        case .previousMarked: "Previous mistake"
        case .keepGame: "Keep this game"
        case .findFamousGame: "Find a classic game"
        case .copyGame: "Copy full notation"
        case .showGames: "Show Games"
        case .showWatch: "Show Watch"
        case .showPuzzles: "Show Puzzles"
        case .showJourneys: "Show Journeys"
        case .journeysLevel: OpeningWords.levelTitle
        }
    }

    /// Keys come from spec/04. Draw, takeback, resign and abort live in the Game menu and the palette, with no key.
    var shortcut: Shortcut? {
        switch self {
        case .newGame: Shortcut("n", .command)
        case .palette: Shortcut("p", [.command, .shift])
        case .settings: Shortcut(",", .command)
        case .readList: Shortcut("r", .command)
        case .openOverview: Shortcut("0", .command)
        case .nextGame: Shortcut("j", .command)
        case .previousGame: Shortcut("j", [.command, .shift])
        case .openRow1: Shortcut("1", .command)
        case .openRow2: Shortcut("2", .command)
        case .openRow3: Shortcut("3", .command)
        case .openRow4: Shortcut("4", .command)
        case .openRow5: Shortcut("5", .command)
        case .openRow6: Shortcut("6", .command)
        case .openRow7: Shortcut("7", .command)
        case .openRow8: Shortcut("8", .command)
        case .openRow9: Shortcut("9", .command)
        case .focus: Shortcut("return", .command)
        case .toggleRail: Shortcut("s", .command)
        case .toggleRecord: Shortcut("l", .command)
        case .flipBoard: Shortcut("f", .option)
        case .nextBoardTheme: Shortcut("t", .option)
        case .nextView: Shortcut("right", [.command, .option])
        case .previousView: Shortcut("left", [.command, .option])
        case .toggleSound: Shortcut("m", .option)
        case .stepBack: Shortcut("left")
        case .stepForward: Shortcut("right")
        case .stepToStart: Shortcut("up")
        case .stepToEnd: Shortcut("down")
        case .sendMove: Shortcut("return")
        case .takeBackMove: Shortcut("escape")
        case .playPause: Shortcut("space")
        case .evaluate: Shortcut("e", .command)
        case .stopEvaluation: Shortcut(".", .command)
        case .openFile: Shortcut("o", .command)
        case .offerDraw, .askTakeback, .resign, .abort, .signIn, .signOut, .tryLine: nil
        case .nextPuzzle, .puzzleAnswer: nil
        case .chat, .gameNote, .claimWin, .claimDraw: nil
        case .copyPGN: Shortcut("c", [.command, .shift])
        case .aboutOpponent: Shortcut("i", .command)
        case .copyFEN: nil
        case .findGame: Shortcut("f", .command)
        case .analyseGame: Shortcut("e", [.command, .shift])
        case .nextMarked: Shortcut("right", .option)
        case .previousMarked: Shortcut("left", .option)
        case .keepGame: Shortcut("k", .command)
        case .findFamousGame: Shortcut("f", [.command, .shift])
        case .copyGame: Shortcut("c", .option)
        case .showGames: Shortcut("1", [.command, .option])
        case .showWatch: Shortcut("2", [.command, .option])
        case .showPuzzles: Shortcut("3", [.command, .option])
        case .showJourneys: Shortcut("4", [.command, .option])
        case .journeysLevel: nil
        }
    }

    var rowNumber: Int? {
        switch self {
        case .openRow1: 1
        case .openRow2: 2
        case .openRow3: 3
        case .openRow4: 4
        case .openRow5: 5
        case .openRow6: 6
        case .openRow7: 7
        case .openRow8: 8
        case .openRow9: 9
        default: nil
        }
    }
}
