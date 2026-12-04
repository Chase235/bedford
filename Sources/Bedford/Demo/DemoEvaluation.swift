import Foundation
import Rules

/// A made-up answer for any position, so Review can show its evaluation band in the demo. It is not an engine's.
/// It stands where a network fetch would, so the demo transport never serves an analysis page.
enum DemoEvaluation {
    static func reply(for url: URL) -> (Data, HTTPURLResponse) {
        let fen = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "fen" }?.value
        func make(_ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let recorded = fen.flatMap { Position(fen: $0) }.flatMap(DemoAnalysis.recorded)
        guard let fen, let position = Position(fen: fen),
            let first = recorded.flatMap({ Move(uci: $0.best) }) ?? position.legalMoves().first
        else {
            return make(404, #"{"error":"Nothing is recorded for that position"}"#)
        }
        // A short line of first legal moves, so the record shows numbered moves and not one bare move.
        var line = [first]
        var current = position.applying(first)
        while line.count < 5, let next = current?.legalMoves().first {
            line.append(next)
            current = current?.applying(next)
        }
        let moves = line.map(\.uci).joined(separator: " ")
        return make(200, #"{"fen":"\#(fen)","knodes":1200,"depth":32,"pvs":[{"moves":"\#(moves)",\#(recorded?.score ?? #""cp":18"#)}]}"#)
    }
}
