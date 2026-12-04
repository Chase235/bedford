import Foundation
import Testing

@testable import Lichess

@Suite("One timer for every stream's silence")
struct SharedLivenessTests {
    @Test("Two watched streams hold one sleeper between them")
    func oneSleeper() async {
        let clock = TestClock()
        let monitor = LivenessMonitor(clock)
        let (first, firstHandle) = AsyncThrowingStream<String, Error>.makeStream()
        let (second, secondHandle) = AsyncThrowingStream<String, Error>.makeStream()
        let one = StreamLiveness.watch(first, clock: clock, silenceLimit: .seconds(15), monitor: monitor)
        let two = StreamLiveness.watch(second, clock: clock, silenceLimit: .seconds(15), monitor: monitor)
        let readers = [one, two].map { stream in
            Task { () -> [String] in
                var seen: [String] = []
                for try await line in stream { seen.append(line) }
                return seen
            }
        }
        #expect(await eventually { clock.sleeperCount == 1 })
        await settle()
        #expect(clock.sleeperCount == 1)
        firstHandle.yield("a")
        secondHandle.yield("b")
        firstHandle.finish()
        secondHandle.finish()
        #expect((try? await readers[0].value) == ["a"])
        #expect((try? await readers[1].value) == ["b"])
        #expect(await eventually { clock.sleeperCount == 0 })
    }

    @Test("A silent stream dies on the shared timer while a live one goes on")
    func onlyTheSilentDies() async {
        let clock = TestClock()
        let monitor = LivenessMonitor(clock)
        let (quiet, quietHandle) = AsyncThrowingStream<String, Error>.makeStream()
        let (busy, busyHandle) = AsyncThrowingStream<String, Error>.makeStream()
        let silent = StreamLiveness.watch(quiet, clock: clock, silenceLimit: .seconds(15), monitor: monitor)
        let alive = StreamLiveness.watch(busy, clock: clock, silenceLimit: .seconds(15), monitor: monitor)
        let quietReader = Task { () -> Void in for try await _ in silent {} }
        let busyReader = Task { () -> [String] in
            var seen: [String] = []
            for try await line in alive { seen.append(line) }
            return seen
        }
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(10))
        await settle()
        busyHandle.yield("")
        await settle()
        clock.advance(by: .seconds(6))
        await #expect(throws: LichessError.streamDead) { try await quietReader.value }
        busyHandle.yield("late")
        busyHandle.finish()
        quietHandle.finish()
        #expect((try? await busyReader.value) == ["", "late"])
    }

    @Test("A blank line keeps the stream alive and is not handed on when the reader does not want it")
    func blankLinesStayHome() async {
        let clock = TestClock()
        let monitor = LivenessMonitor(clock)
        let (source, handle) = AsyncThrowingStream<String, Error>.makeStream()
        let watched = StreamLiveness.watch(
            source, clock: clock, silenceLimit: .seconds(15), monitor: monitor, passesKeepAlives: false)
        let reader = Task { () -> [String] in
            var seen: [String] = []
            for try await line in watched { seen.append(line) }
            return seen
        }
        #expect(await eventually { clock.sleeperCount == 1 })
        clock.advance(by: .seconds(10))
        await settle()
        handle.yield("")
        await settle()
        clock.advance(by: .seconds(10))
        await settle()
        handle.yield("{}")
        handle.finish()
        #expect((try? await reader.value) == ["{}"])
    }
}
