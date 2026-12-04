import AppKit
import AVFoundation
import CoreAudio

enum Haptic: Sendable { case alignment, levelChange }

/// The engine and the trackpad, behind a seam so the board's rules run without a device.
@MainActor
protocol SoundBackend: AnyObject {
    func start() -> Bool
    func pause()
    func schedule(_ buffer: AVAudioPCMBuffer)
    func haptic(_ kind: Haptic)
}

/// The default output device's buffer size. Other apps share it.
protocol OutputBufferDevice: AnyObject {
    func read() -> (device: UInt32, frames: UInt32)?
    func write(device: UInt32, frames: UInt32)
}

@MainActor
final class EngineBackend: SoundBackend {
    private var engine: AVAudioEngine?
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat

    init(format: AVAudioFormat) { self.format = format }

    func start() -> Bool {
        let engine = engine ?? makeEngine()
        self.engine = engine
        if !engine.isRunning {
            do { try engine.start() } catch { return false }
        }
        if !player.isPlaying {
            if #available(macOS 27.0, *) {
                do { try player.playAudio() } catch { return false }
            } else {
                player.play()
            }
        }
        return true
    }

    func pause() {
        player.stop()
        engine?.pause()
    }

    func schedule(_ buffer: AVAudioPCMBuffer) {
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    func haptic(_ kind: Haptic) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = kind == .levelChange ? .levelChange : .alignment
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func makeEngine() -> AVAudioEngine {
        let engine = AVAudioEngine()
        engine.attach(player)
        if #available(macOS 27.0, *) {
            try? engine.connectNode(player, to: engine.mainMixerNode, format: format)
        } else {
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        return engine
    }
}

final class SystemOutputDevice: OutputBufferDevice {
    func read() -> (device: UInt32, frames: UInt32)? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        var frames: UInt32 = 0
        var framesSize = UInt32(MemoryLayout<UInt32>.size)
        var sizeAddress = Self.sizeAddress
        guard AudioObjectGetPropertyData(device, &sizeAddress, 0, nil, &framesSize, &frames) == noErr else { return nil }
        return (device, frames)
    }

    func write(device: UInt32, frames: UInt32) {
        var value = frames
        var address = Self.sizeAddress
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    private static var sizeAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }
}
