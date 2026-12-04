import AVFoundation
import QuartzCore

/// When a game ends in mate, the plate plays a handshake once, at real speed, behind the wordmark: a crop of two hands
/// over a board, pixelated to a few warm tones, multiplied into the plate. It fades in, plays, fades out, and the plate
/// is as it was. Reduce Motion skips it.
extension WordmarkPlate {
    static let handshakeURL = Bundle.module.url(forResource: "handshake", withExtension: "mp4", subdirectory: "Clips")

    @MainActor
    func playHandshake(reduceMotion: Bool) {
        guard !reduceMotion, let url = Self.handshakeURL, sublayers?.contains(where: { $0.name == "handshake" }) != true else { return }
        let player = AVPlayer(url: url)
        player.isMuted = true
        let video = AVPlayerLayer(player: player)
        video.name = "handshake"
        video.videoGravity = .resizeAspectFill
        video.frame = foot.frame
        video.compositingFilter = "multiplyBlendMode"
        video.opacity = 0
        let mask = CAShapeLayer()
        mask.path = foot.path
        mask.frame = video.bounds
        video.mask = mask
        insertSublayer(video, above: foot)
        let length = 3.2
        let fades = CAKeyframeAnimation(keyPath: "opacity")
        fades.values = [0, 0.8, 0.8, 0]
        fades.keyTimes = [0, 0.15, 0.82, 1]
        fades.duration = length
        fades.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn)]
        fades.isRemovedOnCompletion = false
        fades.fillMode = .forwards
        video.add(fades, forKey: "fades")
        player.play()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(length + 0.1))
            guard let video = self?.sublayers?.first(where: { $0.name == "handshake" }) as? AVPlayerLayer else { return }
            video.player?.pause()
            video.removeFromSuperlayer()
        }
    }
}
