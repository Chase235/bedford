import AVFoundation
import Foundation
import AppKit
import Testing
@testable import Board

@Suite("Sound buffers")
struct SoundBufferTests {
    @Test("Every sound, at every weight and variant, is under 300 ms")
    func underThreeHundredMs() {
        for e in SoundEvent.allCases {
            for capture in e == .check ? [false, true] : [false] {
                for w in SoundSynth.weights {
                    for v in 0..<SoundSynth.variantCount {
                        let b = SoundSynth.render(e, weight: w, variant: v, capture: capture)
                        #expect(Double(b.count) / Measure.sr < 0.3, "\(e) w\(w) v\(v)")
                    }
                }
            }
        }
    }

    @Test("Move, capture, castle and end keep 30 to 50 percent of their energy above 300 Hz")
    func highShare() {
        for e in [SoundEvent.move, .capture, .castle, .end] {
            for w in SoundSynth.weights {
                let share = Measure.highShare(SoundSynth.render(e, weight: w, variant: 0))
                #expect((0.30...0.50).contains(share), "\(e) w\(w) share \(share)")
            }
        }
    }

    @Test("The capture's body is lower than the move's at every weight and its peak is about 3 dB higher")
    func captureIsHeavier() {
        for w in SoundSynth.weights {
            let move = SoundSynth.render(.move, weight: w, variant: 0)
            let capture = SoundSynth.render(.capture, weight: w, variant: 0)
            let semitones = 12 * log2(Measure.bodyCentroid(capture) / Measure.bodyCentroid(move))
            #expect(abs(semitones + 2) <= 0.5, "w\(w) body \(semitones) semitones")
            let gap = Measure.peakDB(capture) - Measure.peakDB(move)
            #expect(abs(gap - 3) <= 0.5, "w\(w) peak gap \(gap) dB")
        }
    }

    @Test("Weight lowers pitch at every step and the whole range is about three semitones")
    func weightLowersPitch() {
        for e in [SoundEvent.move, .capture] {
            let f = SoundSynth.weights.map { Measure.lowMode(SoundSynth.render(e, weight: $0, variant: 0)) }
            for i in 1..<f.count { #expect(f[i] < f[i - 1], "\(e) step \(i): \(f)") }
            let span = 12 * log2(f[0] / f[f.count - 1])
            #expect((2.6...3.4).contains(span), "\(e) spans \(span) semitones")
        }
    }

    @Test("A castle's second impact starts about 90 ms after the first")
    func castleGap() throws {
        for w in SoundSynth.weights {
            let onset = try #require(Measure.secondOnsetMs(SoundSynth.render(.castle, weight: w, variant: 0)))
            #expect(abs(onset - 90) <= 3, "w\(w) onset \(onset)")
        }
    }

    @Test("Variants differ in pitch by no more than 1.5 percent")
    func variantsStayClose() {
        let f = (0..<SoundSynth.variantCount).map { Measure.lowMode(SoundSynth.render(.move, weight: 0.5, variant: $0)) }
        for v in f { #expect(abs(v / f[0] - 1) <= 0.016) }
        #expect(Set(f.map { ($0 * 100).rounded() }).count > 1)
    }
}

@MainActor
@Suite("Sound board")
struct SoundBoardTests {
    private func board(idle: TimeInterval = 30, device: FakeDevice = FakeDevice(frames: 512),
                       clock: Clock = Clock(), timer: ManualTimer = ManualTimer()) -> (SoundBoard, FakeBackend, FakeDevice, Clock) {
        let backend = FakeBackend()
        let b = SoundBoard(
            backend: backend, device: device, idleSeconds: idle, now: { clock.t }, bank: Harness.bank, idleTimer: timer)
        return (b, backend, device, clock)
    }

    final class Clock: @unchecked Sendable { var t: TimeInterval = 100 }

    @Test("Rotation never plays the same variant twice running")
    func rotation() {
        let (b, backend, _, _) = board()
        for _ in 0..<40 { b.play(.move, weight: 0.5, haptic: false) }
        let played = backend.scheduled
        #expect(played.count == 40)
        for i in 1..<played.count { #expect(played[i] !== played[i - 1]) }
        #expect(Set(played.map(ObjectIdentifier.init)).count == SoundSynth.variantCount)
    }

    @Test("A muted board plays nothing, asks for no haptic and does not start the engine")
    func muted() {
        let (b, backend, device, _) = board()
        b.isMuted = true
        for e in SoundEvent.allCases { b.play(e, weight: 0.5, haptic: true, capture: true) }
        #expect(backend.scheduled.isEmpty)
        #expect(backend.haptics.isEmpty)
        #expect(backend.starts == 0)
        #expect(device.writes.isEmpty)
        #expect(!b.hasIdleTimer)
    }

    @Test("The haptic is levelChange for a landing that takes a piece, alignment otherwise, and none for end and low time")
    func haptics() {
        let (b, backend, _, _) = board()
        b.play(.move, weight: 0.5, haptic: true)
        b.play(.capture, weight: 0.5, haptic: true)
        b.play(.move, weight: 0.5, haptic: true, capture: true)
        b.play(.check, weight: 0.5, haptic: true)
        b.play(.check, weight: 0.5, haptic: true, capture: true)
        b.play(.castle, weight: 0.5, haptic: true)
        b.play(.end, weight: 0.5, haptic: true)
        b.play(.lowTime, weight: 0.5, haptic: true)
        b.play(.move, weight: 0.5, haptic: false)
        #expect(backend.haptics == [.alignment, .levelChange, .levelChange, .alignment, .levelChange, .alignment])
        #expect(backend.scheduled.count == 9)
    }

    @Test("Low time plays once in 20 seconds")
    func lowTimeLimit() {
        let (b, backend, _, clock) = board()
        b.play(.lowTime, weight: 0, haptic: false)
        clock.t += 19.9
        b.play(.lowTime, weight: 0, haptic: false)
        #expect(backend.scheduled.count == 1)
        clock.t += 0.2
        b.play(.lowTime, weight: 0, haptic: false)
        #expect(backend.scheduled.count == 2)
    }

    @Test("A muted low-time tick does not use up the 20 seconds")
    func mutedLowTime() {
        let (b, backend, _, _) = board()
        b.isMuted = true
        b.play(.lowTime, weight: 0, haptic: false)
        b.isMuted = false
        b.play(.lowTime, weight: 0, haptic: false)
        #expect(backend.scheduled.count == 1)
    }

    @Test("The device buffer is 256 while the engine runs and the old size comes back when it pauses")
    func bufferRestoredOnPause() {
        let timer = ManualTimer()
        let (b, backend, device, _) = board(idle: 0.05, device: FakeDevice(frames: 512), timer: timer)
        b.warm()
        #expect(device.frames == 256)
        #expect(backend.starts == 1)
        timer.advance(by: 0.05)
        #expect(backend.pauses == 1)
        #expect(device.frames == 512)
        #expect(!b.isEngineRunning)
        #expect(!b.hasIdleTimer)
    }

    @Test("The device buffer comes back when the board goes away")
    func bufferRestoredOnRelease() {
        let device = FakeDevice(frames: 1024)
        let backend = FakeBackend()
        var b: SoundBoard? = SoundBoard(backend: backend, device: device, idleSeconds: 30, now: { 0 }, bank: Harness.bank)
        b?.warm()
        #expect(device.frames == 256)
        b = nil
        #expect(device.frames == 1024)
        #expect(backend.pauses == 1)
    }

    @Test("Quitting inside the idle window gives the buffer size back")
    func bufferRestoredOnTerminate() {
        let backend = FakeBackend(), device = FakeDevice(frames: 512), center = NotificationCenter()
        let b = SoundBoard(
            backend: backend, device: device, idleSeconds: 30, now: { 0 }, bank: Harness.bank, notifications: center)
        b.warm()
        #expect(device.frames == 256)
        center.post(name: NSApplication.willTerminateNotification, object: nil)
        #expect(device.frames == 512)
        #expect(backend.pauses == 1)
        #expect(!b.isEngineRunning && !b.hasIdleTimer)
    }

    @Test("A shutdown restores the size, and a second one does nothing")
    func shutdownOnce() {
        let (b, backend, device, _) = board(device: FakeDevice(frames: 1024))
        b.warm()
        b.shutdown()
        b.shutdown()
        #expect(device.frames == 1024)
        #expect(backend.pauses == 1)
    }

    @Test("A size another app set in the meantime is left alone")
    func foreignSizeKept() {
        let timer = ManualTimer()
        let (b, _, device, _) = board(idle: 0.05, device: FakeDevice(frames: 512), timer: timer)
        b.warm()
        device.frames = 128
        timer.advance(by: 0.05)
        #expect(device.frames == 128)
    }

    @Test("A device already at 256 is not written to")
    func alreadyRight() {
        let (b, _, device, _) = board(device: FakeDevice(frames: 256))
        b.warm()
        #expect(device.writes.isEmpty)
    }

    @Test("At rest there is no engine and no timer, and the timer lives only while the engine runs")
    func idleLifecycle() {
        let timer = ManualTimer()
        let (b, backend, _, _) = board(idle: 0.05, timer: timer)
        #expect(!b.isEngineRunning)
        #expect(!b.hasIdleTimer)
        #expect(backend.starts == 0)
        b.play(.move, weight: 0, haptic: false)
        #expect(b.hasIdleTimer)
        timer.advance(by: 0.05)
        #expect(!b.hasIdleTimer)
        #expect(backend.pauses == 1)
        b.play(.move, weight: 0, haptic: false)
        #expect(backend.starts == 2)
        #expect(b.hasIdleTimer)
    }

    @Test("A sound pushes the pause back")
    func soundDelaysPause() {
        let timer = ManualTimer()
        let (b, backend, _, _) = board(idle: 1.0, timer: timer)
        b.warm()
        timer.advance(by: 0.6)
        b.play(.move, weight: 0, haptic: false)
        timer.advance(by: 0.6)
        #expect(backend.pauses == 0)
        timer.advance(by: 0.4)
        #expect(backend.pauses == 1)
    }
}

@MainActor
@Suite("Sound on this Mac's device", .enabled(if: ProcessInfo.processInfo.environment["BEDFORD_AUDIO"] != nil))
struct SoundDeviceTests {
    @Test("The real engine takes 256 and gives back the size it found")
    func realDevice() throws {
        let device = SystemOutputDevice()
        let before = try #require(device.read())
        let timer = ManualTimer()
        let b = SoundBoard(backend: nil, device: device, idleSeconds: 0.5, now: { 0 }, idleTimer: timer)
        b.warm()
        try #require(b.isEngineRunning)
        #expect(device.read()?.frames == 256)
        timer.advance(by: 0.5)
        #expect(!b.isEngineRunning)
        #expect(device.read()?.frames == before.frames)
    }
}
