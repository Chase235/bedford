import Foundation
import Testing

@testable import BedfordApp

private final class Where: @unchecked Sendable {
    private let lock = NSLock()
    private var flags: [Bool] = []
    func note(_ onMain: Bool) { lock.withLock { flags.append(onMain) } }
    var all: [Bool] { lock.withLock { flags } }
}

@MainActor
@Suite("The library load and the main actor")
struct LibraryLoadTests {
    @Test("The library is read and parsed off the main actor, and the model only receives the result")
    func offMain() async {
        let seen = Where()
        let made = AppModel.makeDemo(
            timing: TestClock(), clock: .following(TestClock(), origin: .now),
            library: {
                seen.note(pthread_main_np() != 0)
                return stubLibrary()
            }, populated: false)
        await made.model.startSession()
        await made.model.loadLibrary()
        #expect(seen.all == [false])
        #expect(made.model.library.count == 2)
    }

    @Test("A library that fails to load leaves the rail empty and says so")
    func failure() async {
        struct Broken: Error {}
        let made = AppModel.makeDemo(
            timing: TestClock(), clock: .following(TestClock(), origin: .now), library: { throw Broken() }, populated: false)
        await made.model.startSession()
        await made.model.loadLibrary()
        #expect(made.model.library.isEmpty)
        #expect(made.model.notice == "The library of games could not be read.")
    }
}
