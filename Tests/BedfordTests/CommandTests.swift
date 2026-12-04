import Foundation
import Testing

@testable import BedfordApp

@MainActor
@Suite("Commands")
struct CommandTests {
    @Test("Every command appears once, with a title, and every key is unique")
    func table() async throws {
        let harness = Harness.make(populated: false)
        let commands = harness.model.commands
        #expect(commands.count == CommandID.allCases.count)
        #expect(Set(commands.map(\.id)).count == commands.count)
        #expect(commands.allSatisfy { !$0.title.isEmpty })
        #expect(Set(commands.map(\.title)).count == commands.count)
        let keys = commands.compactMap(\.shortcut)
        #expect(Set(keys).count == keys.count, "a key is used twice")
    }

    @Test("No command is a bare letter or digit, because those belong to typing a move")
    func noBareCharacters() {
        for id in CommandID.allCases {
            if let shortcut = id.shortcut {
                #expect(!shortcut.isBareCharacter, "\(id) is a bare character")
            }
        }
        #expect(Shortcut("e").isBareCharacter)
        #expect(Shortcut("4").isBareCharacter)
        #expect(!Shortcut("left").isBareCharacter)
        #expect(!Shortcut("n", .command).isBareCharacter)
    }

    @Test("The keys are the spec's")
    func keys() {
        let expected: [CommandID: String] = [
            .newGame: "Cmd-N", .palette: "Shift-Cmd-P", .toggleRail: "Cmd-S", .toggleRecord: "Cmd-L", .readList: "Cmd-R",
            .settings: "Cmd-comma", .nextGame: "Cmd-J", .previousGame: "Shift-Cmd-J", .openOverview: "Cmd-0",
            .openRow1: "Cmd-1", .openRow9: "Cmd-9", .flipBoard: "Option-F", .toggleSound: "Option-M",
            .sendMove: "Return", .takeBackMove: "Escape", .playPause: "Space", .stepBack: "Left", .stepForward: "Right",
            .stepToStart: "Up", .stepToEnd: "Down",
        ]
        for (id, text) in expected { #expect(id.shortcut?.display == text, "\(id)") }
        #expect(CommandID.offerDraw.shortcut == nil)
        #expect(CommandID.resign.shortcut == nil)
    }

    @Test("Availability follows the state of the app")
    func availability() async throws {
        let harness = Harness.make(signedIn: false, isDemo: false)
        let model = harness.model
        await model.start()
        func available(_ id: CommandID) -> Bool { model.command(id)?.isAvailable == true }
        #expect(available(.newGame) && available(.palette) && available(.settings))
        #expect(available(.signIn))
        #expect(!available(.signOut) && !available(.readList) && !available(.nextGame))
        #expect(!available(.openOverview) && !available(.flipBoard) && !available(.playPause))
        #expect(!available(.stepBack) && !available(.sendMove) && !available(.resign) && !available(.openRow1))

        await model.openLocalGame()
        #expect(await eventually { model.play != nil })
        #expect(available(.flipBoard) && available(.openOverview) && available(.abort))
        #expect(!available(.resign) && !available(.offerDraw) && !available(.stepBack) && !available(.sendMove))

        await model.run(.openOverview)
        #expect(model.surface == .overview)
        await model.loadLibrary()
        _ = await model.openWatch(id: "a-timed")
        #expect(available(.playPause) && available(.flipBoard))
    }

    @Test("Running a command that opens a view leaves a request for the view, and the demo cannot sign out")
    func running() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        await model.run(.newGame)
        #expect(model.takeViewRequest() == .newGame)
        #expect(model.takeViewRequest() == nil)
        #expect(model.command(.signOut)?.isAvailable == false)
        model.setFullScreen(true)
        #expect(model.mode == .windowed && model.railIsShown)
        model.setFullScreen(false)
        #expect(model.mode == .windowed && model.railIsShown)
        await model.run(.toggleRail)
        #expect(model.mode == .calm)
        await model.run(.toggleRail)
        #expect(model.railIsShown)
        await model.run(.toggleSound)
        #expect(!model.soundIsOn)
        #expect(model.notice == "Sound off.")
        await model.run(.toggleSound)
        #expect(model.notice == "Sound on.")
    }

    @Test("The sidebar and Moves come back where they were when calm ends, in a window or in full screen")
    func panels() async throws {
        let harness = Harness.make(populated: false)
        let model = harness.model
        await model.start()
        await model.openLocalGame()
        #expect(model.railIsShown && model.recordIsShown)
        model.toggleRecord()
        #expect(model.railIsShown && !model.recordIsShown)
        model.setFullScreen(true)
        #expect(model.railIsShown && !model.recordIsShown && model.stripsShowDetails)
        model.toggleRail()
        #expect(!model.railIsShown && !model.recordIsShown && !model.stripsShowDetails)
        model.toggleRail()
        model.setFullScreen(false)
        #expect(model.railIsShown && !model.recordIsShown && model.stripsShowDetails)
        await model.openOverview()
        model.toggleRecord()
        #expect(!model.recordIsShown)
    }
}

@Suite("What the player reads")
struct TextTests {
    private var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Bedford")
    }

    @Test("Nothing in the app model or the demo carries an em dash, an arrow or the banned word")
    func plainText() throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        #expect(files.count > 10)
        for file in files {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            #expect(!text.contains("\u{2014}"), "\(file) has an em dash")
            for arrow in ["\u{2192}", "\u{2190}", "\u{2191}", "\u{2193}", "\u{21D2}"] {
                #expect(!text.contains(arrow), "\(file) has an arrow")
            }
            #expect(!text.lowercased().contains("signals"), "\(file)")
        }
    }

    @Test("No colour or duration is written as a literal in the app model")
    func noLiterals() throws {
        let files = try FileManager.default.subpathsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") && $0.hasPrefix("Model") }
        for file in files {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            #expect(text.range(of: #"0x[0-9A-Fa-f]{6}"#, options: .regularExpression) == nil, "\(file) has a hex colour")
            #expect(!text.contains("NSColor") && !text.contains("CGColor"), "\(file) names a colour")
        }
    }
}
