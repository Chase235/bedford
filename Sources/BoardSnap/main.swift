import AppKit
import Board
import Design
import Foundation
import Rules

// BoardSnap: draws BoardView offscreen. `boardsnap stills <out>` writes the review images,
// `boardsnap sequence <out> <frames>` plays the scripted game to numbered frames and an mp4.

_ = NSApplication.shared

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: boardsnap stills <out dir> | boardsnap sequence <out dir> <frames dir>")
    exit(2)
}

let breyer = "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3 Nb8 d4 Nbd7"

@MainActor
func middlegame(_ appearance: Design.Appearance, q: Int, scale: CGFloat, orientation: Side = .white) -> Rig {
    var position = Position.start
    var last: Move?
    for san in breyer.split(separator: " ") {
        let move = position.move(san: String(san))!
        position = position.applying(move)!
        last = move
    }
    return Rig(q: q, scale: scale, appearance: appearance, position: position, orientation: orientation, lastMove: last)
}

@MainActor
func stills(_ out: String) {
    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    let scale: CGFloat = 2
    func pair(_ appearance: Design.Appearance, q: Int) -> [CGImage] {
        [framed(Rig(q: q, scale: scale, appearance: appearance)), framed(middlegame(appearance, q: q, scale: scale))]
    }
    writePNG(sheet(pair(.graphite, q: 89), appearance: .graphite, columns: 2), to: out + "/board-89.png")
    writePNG(sheet(pair(.graphite, q: 104), appearance: .graphite, columns: 2), to: out + "/board-104.png")
    writePNG(
        sheet(pair(.day, q: 89) + pair(.day, q: 104), appearance: .day, columns: 2), to: out + "/board-day.png")

    let lifted = Rig(q: 104, scale: scale)
    let start = lifted.center(Square(name: "g1")!)
    lifted.press(Square(name: "g1")!)
    lifted.move(pointerTo: lifted.center(Square(name: "f3")!), over: 0.5, from: start)
    lifted.run(0.6)
    writePNG(framed(lifted, caption: "Knight lifted over f3"), to: out + "/board-lifted.png")

    let placed = Rig(q: 104, scale: scale)
    placed.drag(Square(name: "e2")!, to: Square(name: "e4")!)
    placed.run(0.8)
    writePNG(framed(placed, caption: "e4 placed"), to: out + "/board-placed.png")
    placed.send()
    placed.run(0.4)
    writePNG(framed(placed, caption: "e4 sent"), to: out + "/board-sent.png")

    let notes = middlegame(.graphite, q: 104, scale: scale)
    for (a, b) in [("g1", "f3"), ("c4", "f7"), ("d1", "d8")] {
        let from = Square(name: a)!, to = Square(name: b)!
        notes.view.rightPointerDown(at: notes.center(from))
        notes.view.rightPointerUp(at: notes.center(to))
    }
    for name in ["e5", "d4"] {
        let square = Square(name: name)!
        notes.view.rightPointerDown(at: notes.center(square))
        notes.view.rightPointerUp(at: notes.center(square))
    }
    notes.run(0.1)
    writePNG(framed(notes, caption: "Two arrows and two marked squares"), to: out + "/board-notes.png")

    let turned = middlegame(.graphite, q: 89, scale: scale, orientation: .black)
    writePNG(framed(turned, caption: "Black at the bottom"), to: out + "/board-turned.png")

    let ended = Rig(q: 104, scale: scale, kind: .realTime)
    runFoolsMate(ended)
    ended.run(2.5)
    writePNG(framed(ended, caption: "Checkmate. Black wins."), to: out + "/board-ended.png")

    let contrast = middlegame(.graphite, q: 89, scale: scale)
    contrast.view.increaseContrastOverride = true
    contrast.view.loadSpritesNow()
    contrast.set(contrast.model)
    let normal = middlegame(.graphite, q: 89, scale: scale)
    writePNG(
        sheet([framed(normal, caption: "Standard"), framed(contrast, caption: "Increase Contrast")], appearance: .graphite, columns: 2),
        to: out + "/board-contrast.png")
}

@MainActor
func harden(_ out: String) {
    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    let scale: CGFloat = 2
    func name(_ s: String) -> Square { Square(name: s)! }

    let turned = middlegame(.graphite, q: 89, scale: scale, orientation: .black)
    writePNG(framed(turned, caption: "Black at the bottom"), to: out + "/harden-turned.png")

    let rest = middlegame(.graphite, q: 104, scale: scale)
    _ = rest.view.becomeFirstResponder()
    writePNG(framed(rest, caption: "At rest with focus: no frame"), to: out + "/harden-rest.png")

    let steer = middlegame(.graphite, q: 104, scale: scale)
    _ = steer.view.becomeFirstResponder()
    steer.view.steer(dx: 1, dy: -1)
    steer.view.steer(dx: 1, dy: -1)
    writePNG(framed(steer, caption: "Steering: the frame follows Option-arrows"), to: out + "/harden-steer.png")

    func arrows(_ appearance: Design.Appearance) -> CGImage {
        let rig = middlegame(appearance, q: 104, scale: scale)
        for (a, b) in [("d1", "d4"), ("c4", "f7"), ("f3", "e5"), ("a1", "a4"), ("e1", "e3"), ("b1", "c3")] {
            rig.view.rightPointerDown(at: rig.center(name(a)))
            rig.view.rightPointerUp(at: rig.center(name(b)))
        }
        return framed(rig, caption: "Arrows over light and dark pieces and squares")
    }
    writePNG(sheet([arrows(.graphite), arrows(.day)], appearance: .graphite, columns: 2), to: out + "/harden-arrows.png")

    func knights(_ q: Int) -> CGImage {
        sheet(
            [framed(middlegame(.graphite, q: q, scale: scale)), framed(middlegame(.day, q: q, scale: scale))],
            appearance: .graphite, columns: 2)
    }
    writePNG(knights(89), to: out + "/harden-knights-89.png")
    writePNG(knights(44), to: out + "/harden-knights-44.png")
}

@MainActor
func runFoolsMate(_ rig: Rig) {
    rig.drag(Square(name: "f2")!, to: Square(name: "f3")!)
    rig.run(0.3)
    rig.confirmSentMove("f3")
    rig.run(0.4)
    rig.opponent("e5")
    rig.run(0.6)
    rig.drag(Square(name: "g2")!, to: Square(name: "g4")!)
    rig.run(0.3)
    rig.confirmSentMove("g4")
    rig.run(0.4)
    rig.opponent("Qh4#")
}

@MainActor
func sequence(_ out: String, _ frames: String) {
    let fm = FileManager.default
    try? fm.removeItem(atPath: frames)
    try? fm.createDirectory(atPath: frames, withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    let rig = Rig(q: 89, scale: 1, appearance: .graphite)
    var index = 0
    var caption = "Start"
    func name(_ s: String) -> Square { Square(name: s)! }
    rig.onFrame = {
        writePNG(framed(rig, caption: caption), to: String(format: "%@/f%05d.png", frames, index))
        index += 1
    }
    func mark(_ text: String) {
        caption = text
        print(String(format: "frame %05d  %@", index, text))
    }
    rig.run(0.3)
    mark("Placed pawn move, drag e2 to e4")
    rig.drag(name("e2"), to: name("e4"), seconds: 0.6)
    rig.run(0.9)
    mark("Return sends it")
    rig.send()
    rig.run(0.5)
    mark("Opponent move arrives, e5")
    rig.opponent("e5")
    rig.run(0.6)
    mark("Illegal drop, knight g1 to g5")
    rig.drag(name("g1"), to: name("g5"), seconds: 0.5)
    rig.run(0.6)
    mark("Flick, knight g1 to f3")
    rig.flick(name("g1"), to: name("f3"), speed: 700)
    rig.run(0.9)
    rig.send()
    rig.run(0.3)
    rig.opponent("Nc6")
    rig.run(0.6)
    mark("Capture, Nf3 takes e5")
    rig.drag(name("f3"), to: name("e5"), seconds: 0.6)
    rig.run(0.9)
    rig.send()
    rig.run(0.3)
    mark("Opponent captures back")
    rig.opponent("Nxe5")
    rig.run(0.6)
    rig.drag(name("d2"), to: name("d4"), seconds: 0.4)
    rig.run(0.5)
    rig.send()
    rig.opponent("Ng6")
    rig.run(0.6)
    mark("Typed move, Bc4 cuts in lifted")
    rig.view.playTypedMove(rig.move("Bc4"))
    rig.run(0.8)
    rig.send()
    rig.opponent("Nf6")
    rig.run(0.6)
    mark("Castle, rook one beat behind")
    rig.drag(name("e1"), to: name("g1"), seconds: 0.6)
    rig.run(1.0)
    rig.send()
    rig.run(0.3)
    mark("Arriving move, Bc5")
    rig.opponent("Bc5")
    rig.run(0.8)
    mark("End of a game")
    var fresh = BoardModel(position: .start, movableSide: .white)
    fresh.kind = .realTime
    rig.set(fresh)
    rig.run(0.3)
    runFoolsMate(rig)
    rig.run(2.0)
    mark("Done")
    rig.run(0.4)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    process.arguments = [
        "-y", "-loglevel", "error", "-framerate", "60", "-i", frames + "/f%05d.png", "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2", "-c:v", "libx264", "-pix_fmt",
        "yuv420p", "-crf", "16", out + "/sequence.mp4",
    ]
    try? process.run()
    process.waitUntilExit()
    print("frames \(index), ffmpeg status \(process.terminationStatus)")
}

/// One PNG per line of `list`: `name|fen|last move in UCI or -|white or black`, drawn with the app's board.
@MainActor
func positions(_ out: String, _ list: String) {
    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    guard let text = try? String(contentsOfFile: list, encoding: .utf8) else { return print("no list at \(list)") }
    for line in text.split(separator: "\n") {
        let parts = line.split(separator: "|").map(String.init)
        guard parts.count == 4, let position = Position(fen: parts[1]) else { print("skipped \(line)"); continue }
        let rig = Rig(q: 64, scale: 2, position: position, orientation: parts[3] == "black" ? .black : .white,
                      lastMove: parts[2] == "-" ? nil : Move(uci: parts[2]))
        writePNG(framed(rig), to: "\(out)/\(parts[0]).png")
    }
}

/// Replays a classic game from a PGN at the app's speed for the opening, then ramps into a time-lapse,
/// writing frames for ffmpeg: the sketch of the Journeys home hero.
@MainActor func classic(_ out: String, _ pgnPath: String) {
    let fm = FileManager.default
    try? fm.removeItem(atPath: out)
    try? fm.createDirectory(atPath: out, withIntermediateDirectories: true)
    guard let text = try? String(contentsOfFile: pgnPath, encoding: .utf8) else { return print("no pgn at \(pgnPath)") }
    let body = text.split(separator: "\n").filter { !$0.hasPrefix("[") }.joined(separator: " ")
        .replacingOccurrences(of: "\\{[^}]*\\}", with: " ", options: .regularExpression)
    let sans = body.split(whereSeparator: \.isWhitespace).map(String.init).compactMap { token -> String? in
        let t = token.replacingOccurrences(of: "^[0-9]+\\.+", with: "", options: .regularExpression)
        return t.isEmpty || ["1-0", "0-1", "1/2-1/2", "*"].contains(t) ? nil : t
    }
    let rig = Rig(q: 64, scale: 2)
    let opening = 6, lapse = 8.0
    var rate = 1.0, budget = 0.0, index = 0
    rig.onFrame = {
        budget += 1 / rate
        guard budget >= 1 else { return }
        budget -= 1
        writePNG(framed(rig), to: String(format: "%@/f%05d.png", out, index))
        index += 1
    }
    rig.run(1.0)
    for (i, san) in sans.enumerated() {
        let ramp = min(1, max(0, Double(i - opening) / 10))
        rate = 1 + (lapse - 1) * ramp * ramp * (3 - 2 * ramp)
        if i >= sans.count - 2 { rate = 1 }
        rig.opponent(san)
        rig.run(i < opening || i >= sans.count - 2 ? 1.2 : 0.62)
    }
    rate = 1
    rig.run(2.5)
    print("\(sans.count) plies, \(index) frames")
}

MainActor.assumeIsolated {
    switch arguments[1] {
    case "stills": stills(arguments[2])
    case "harden": harden(arguments[2])
    case "positions" where arguments.count >= 4: positions(arguments[2], arguments[3])
    case "sequence" where arguments.count >= 4: sequence(arguments[2], arguments[3])
    case "classic" where arguments.count >= 4: classic(arguments[2], arguments[3])
    default: print("unknown command")
    }
}
