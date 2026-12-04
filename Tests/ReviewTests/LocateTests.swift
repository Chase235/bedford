import Foundation
import Testing

@testable import Review

@Suite("Finding the engine")
struct EngineLocationTests {
    private let support = URL(fileURLWithPath: "/tmp/bedford-support")

    @Test("The support folder wins, then Homebrew on Apple silicon, then the older Homebrew path")
    func order() throws {
        let all: @Sendable (String) -> Bool = { _ in true }
        #expect(try Engine.locate(supportFolder: support, isExecutable: all).get().path == "/tmp/bedford-support/engine")
        let homebrew: @Sendable (String) -> Bool = { $0 == "/opt/homebrew/bin/stockfish" || $0 == "/usr/local/bin/stockfish" }
        #expect(try Engine.locate(supportFolder: support, isExecutable: homebrew).get().path == "/opt/homebrew/bin/stockfish")
        let older: @Sendable (String) -> Bool = { $0 == "/usr/local/bin/stockfish" }
        #expect(try Engine.locate(supportFolder: support, isExecutable: older).get().path == "/usr/local/bin/stockfish")
    }

    @Test("A file that is not executable is passed over")
    func notExecutable() throws {
        let onlyLast: @Sendable (String) -> Bool = { $0 == "/usr/local/bin/stockfish" }
        #expect(try Engine.locate(supportFolder: support, isExecutable: onlyLast).get().lastPathComponent == "stockfish")
    }

    @Test("With none found it says so in plain words and lists where it looked")
    func none() {
        guard case .failure(let missing) = Engine.locate(supportFolder: support, isExecutable: { _ in false }) else {
            Issue.record("an engine was found")
            return
        }
        #expect(missing.searched.count == 4)
        #expect(missing.words == "No engine is installed. Install Stockfish with Homebrew, or put it in Bedford's support folder, to evaluate positions the cloud does not hold.")
    }

    @Test("A real executable in a real support folder is found with the default check, and a file without the bit is not")
    func realFile() throws {
        let fake = try FakeEngine()
        defer { fake.remove() }
        let folder = fake.url.deletingLastPathComponent()
        #expect(try Engine.locate(supportFolder: folder).get() == fake.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fake.url.path)
        if case .success(let url) = Engine.locate(supportFolder: folder) {
            #expect(url != fake.url)
        }
    }
}
