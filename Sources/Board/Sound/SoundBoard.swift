import AppKit
import AVFoundation
import Dispatch
import Foundation

public enum SoundEvent: String, CaseIterable, Sendable { case move, capture, check, castle, end, lowTime }

/// Every buffer the board plays, rendered once. Rendering takes tens of milliseconds, so the view builds a bank off
/// the main thread and hands it to the board.
public final class SoundBank: @unchecked Sendable {
    fileprivate struct Key: Hashable { var event: SoundEvent; var capture: Bool }
    fileprivate let buffers: [Key: [[AVAudioPCMBuffer]]]

    /// One bank for the run: the buffers are never changed, and every view that renders its own pays for the synth again.
    public static let shared = render()

    /// Slow and synchronous: 7 sounds in 5 weights and 8 variants.
    public static func render() -> SoundBank {
        let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)!
        // A capturing move is the capture sound, so only the check keeps a second set.
        var keys = SoundEvent.allCases.map { Key(event: $0, capture: false) }
        keys.append(Key(event: .check, capture: true))
        var made: [Key: [[AVAudioPCMBuffer]]] = [:]
        for key in keys {
            made[key] = SoundSynth.weights.map { w in
                (0..<SoundSynth.variantCount).map { v in
                    pcm(SoundSynth.render(key.event, weight: w, variant: v, capture: key.capture), format: format)
                }
            }
        }
        return SoundBank(buffers: made)
    }

    private init(buffers: [Key: [[AVAudioPCMBuffer]]]) { self.buffers = buffers }

    private static func pcm(_ samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        b.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return b
    }
}

/// The one-shot timer behind the idle pause. Tests drive it by hand.
@MainActor
protocol IdleTimer: AnyObject {
    var isArmed: Bool { get }
    /// Sets the deadline, moving it if one is already set.
    func arm(after seconds: TimeInterval, fire: @escaping @MainActor () -> Void)
    func cancel()
}

@MainActor
final class DispatchIdleTimer: IdleTimer {
    private var source: DispatchSourceTimer?

    var isArmed: Bool { source != nil }

    func arm(after seconds: TimeInterval, fire: @escaping @MainActor () -> Void) {
        let timer: DispatchSourceTimer
        if let source {
            timer = source
        } else {
            timer = DispatchSource.makeTimerSource(queue: .main)
            timer.setEventHandler { MainActor.assumeIsolated { fire() } }
            source = timer
            timer.resume()
        }
        timer.schedule(deadline: .now() + seconds)
    }

    func cancel() {
        source?.cancel()
        source = nil
    }
}

/// Weight runs from 0 for a pawn to 1 for a king, and haptic is for a dragged piece only.
@MainActor
public final class SoundBoard {
    public var isMuted = false

    static let bufferFrames: UInt32 = 256
    static let idleSeconds: TimeInterval = 30
    static let lowTimeGap: TimeInterval = 20

    private typealias Key = SoundBank.Key

    private let backend: SoundBackend
    private let device: OutputBufferDevice
    private let idleSeconds: TimeInterval
    private let now: () -> TimeInterval
    private let buffers: [Key: [[AVAudioPCMBuffer]]]
    private var cursor: [Key: [Int]]
    private let idleTimer: any IdleTimer
    private var held: (device: UInt32, original: UInt32)?
    private var lastLowTime: TimeInterval?
    private var terminationObserver: (any NSObjectProtocol)?
    private let notifications: NotificationCenter
    private(set) var isEngineRunning = false

    /// `bank` nil renders the sounds here, on the calling thread.
    public convenience init(bank: SoundBank? = nil) {
        self.init(backend: nil, device: SystemOutputDevice(), idleSeconds: Self.idleSeconds,
                  now: { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }, bank: bank)
    }

    init(backend: SoundBackend?, device: OutputBufferDevice, idleSeconds: TimeInterval, now: @escaping () -> TimeInterval,
         bank: SoundBank? = nil, notifications: NotificationCenter = .default, idleTimer: (any IdleTimer)? = nil) {
        self.idleTimer = idleTimer ?? DispatchIdleTimer()
        let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)!
        self.backend = backend ?? EngineBackend(format: format)
        self.device = device
        self.idleSeconds = idleSeconds
        self.now = now
        self.notifications = notifications
        buffers = (bank ?? SoundBank.shared).buffers
        cursor = buffers.mapValues { _ in Array(repeating: 0, count: SoundSynth.weights.count) }
        // The device-wide buffer size is ours to give back, even when the app quits inside the idle window.
        terminationObserver = notifications.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.shutdown() } }
    }

    isolated deinit {
        pause()
        if let terminationObserver { notifications.removeObserver(terminationObserver) }
    }

    /// Stops the engine and puts the output buffer size back. The app calls it on the way out.
    public func shutdown() { pause() }

    /// Starts the engine so it is warm when the piece lands.
    public func warm() {
        startIfNeeded()
        armIdleTimer()
    }

    /// `capture` is true when the landing also takes a piece.
    public func play(_ event: SoundEvent, weight: Double, haptic: Bool, capture: Bool = false) {
        guard !isMuted else { return }
        if event == .lowTime {
            let t = now()
            if let last = lastLowTime, t - last < Self.lowTimeGap { return }
            lastLowTime = t
        }
        startIfNeeded()
        let takes = capture || event == .capture
        let key: Key
        switch event {
        case .move, .capture: key = Key(event: takes ? .capture : .move, capture: false)
        case .check: key = Key(event: .check, capture: capture)
        default: key = Key(event: event, capture: false)
        }
        if isEngineRunning, let set = buffers[key], var next = cursor[key] {
            let w = SoundSynth.weightIndex(weight)
            backend.schedule(set[w][next[w]])
            next[w] = (next[w] + 1) % SoundSynth.variantCount
            cursor[key] = next
        }
        if haptic, event != .end, event != .lowTime {
            backend.haptic(takes ? .levelChange : .alignment)
        }
        armIdleTimer()
    }

    var hasIdleTimer: Bool { idleTimer.isArmed }

    private func startIfNeeded() {
        guard !isEngineRunning else { return }
        takeBufferSize()
        isEngineRunning = backend.start()
        if isEngineRunning { takeBufferSize() } else { returnBufferSize() }
    }

    private func pause() {
        idleTimer.cancel()
        guard isEngineRunning else { return }
        backend.pause()
        isEngineRunning = false
        returnBufferSize()
    }

    // The timer exists only while the engine runs, and moving its deadline keeps it one-shot.
    private func armIdleTimer() {
        guard isEngineRunning else { return }
        idleTimer.arm(after: idleSeconds) { [weak self] in self?.pause() }
    }

    private func takeBufferSize() {
        guard let current = device.read() else { return }
        if held == nil { held = (current.device, current.frames) }
        if current.frames != Self.bufferFrames { device.write(device: current.device, frames: Self.bufferFrames) }
    }

    // If another app has changed the size since, it is theirs to keep.
    private func returnBufferSize() {
        guard let h = held else { return }
        held = nil
        guard let current = device.read(), current.device == h.device, current.frames == Self.bufferFrames else { return }
        device.write(device: h.device, frames: h.original)
    }
}
