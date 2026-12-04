import AppKit
import Design
import QuartzCore
import Rules

extension BoardView {
    /// A theme change washes across the field: the old squares fade out by diagonal, one beat apart, starting at the
    /// player's own corner, so the new colors arrive like a wave rather than a cut. Under Reduce Motion it cuts.
    func themeChanged(from old: BoardTheme, animated: Bool) {
        let wash = !animated || reduceMotion || geometry.q <= 0 ? nil : washLayer(BoardPalette(palette, theme: old, increasedContrast: increaseContrast))
        piecesFadeOnArrival = animated && !reduceMotion
        restage()
        guard let wash else { return }
        stage.card.addSublayer(wash)
        let now = CACurrentMediaTime()
        let curve = CAMediaTimingFunction(controlPoints: Motion.markCurve.x1, Motion.markCurve.y1, Motion.markCurve.x2, Motion.markCurve.y2)
        var last: CFTimeInterval = 0
        for case let square as CALayer in wash.sublayers ?? [] {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.beginTime = now + (square.value(forKey: "delay") as? Double ?? 0)
            fade.duration = Motion.markDuration
            fade.timingFunction = curve
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            square.add(fade, forKey: "wash")
            last = max(last, fade.beginTime + fade.duration)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (last - now) + 0.05) { [weak wash] in wash?.removeFromSuperlayer() }
    }

    private func washLayer(_ old: BoardPalette) -> CALayer {
        let wash = CALayer()
        wash.frame = CGRect(x: 0, y: 0, width: stage.side, height: stage.side)
        for square in Square.all {
            let tile = CALayer()
            tile.frame = stage.up(geometry.rect(square))
            tile.backgroundColor = old.tone(of: square).cgColor()
            let fromPlayer = model.orientation == .white ? square.file + square.rank : 14 - square.file - square.rank
            tile.setValue(Double(fromPlayer) * Motion.beat, forKey: "delay")
            wash.addSublayer(tile)
        }
        return wash
    }

    func fadePiecesIn() {
        guard piecesFadeOnArrival else { return }
        piecesFadeOnArrival = false
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Motion.markDuration
        stage.piecesLayer.add(fade, forKey: "theme")
    }
}
