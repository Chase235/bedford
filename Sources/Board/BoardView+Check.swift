import AppKit
import Design
import QuartzCore
import Rules

/// How the board marks a check, chosen in Settings. A mate marks the same way once, then holds until analysis starts
/// or the board leaves the position.
public enum CheckStyle: String, CaseIterable, Sendable {
    /// The squares from the checking piece to the king light in turn, green at the attacker and red at the king.
    case line
    /// The matte flashes red along the edge of the side in check and green along the other.
    case matte
    /// The king's square beats twice in red and the checking piece's square lifts once in green.
    case squares
}

/// What the matte is told, since the matte is not the board's to draw.
public enum CheckMark: Sendable, Equatable {
    case check(dangerAtTop: Bool)
    case mate(dangerAtTop: Bool)
    /// A board that opens on a mate holds without the flash.
    case hold(dangerAtTop: Bool)
    case clear
}

extension BoardView {
    static let mateHoldOpacity: Float = 0.6
    private static let flashName = "checkFlash"
    private static let holdName = "mateHold"

    private enum Beat {
        case sweep, double, single

        var values: [Float] {
            switch self {
            case .sweep: [0, 1, 1]
            case .double: [0, 1, 0.35, 0.85]
            case .single: [0, 1]
            }
        }

        var keyTimes: [NSNumber] {
            switch self {
            case .sweep: [0, 0.15, 0.55, 1]
            case .double: [0, 0.1, 0.26, 0.38, 1]
            case .single: [0, 0.2, 1]
            }
        }

        var duration: Double {
            switch self {
            case .sweep: 1.0
            case .double: 0.9
            case .single: 0.76
            }
        }
    }

    /// After a move gives check, the board marks it once in the chosen style, a beat after the piece lands.
    func markCheck(_ old: BoardModel, _ new: BoardModel, animated: Bool) {
        guard animated, new.position.isCheck, new.position.key != old.position.key, let king = new.checkSquare else { return }
        let key = new.position.key
        let mate = new.position.isCheckmate
        if mate { pulsingMate = key }
        _ = after(0.3) { [weak self] in
            guard let self else { return }
            guard model.position.key == key else {
                if pulsingMate == key { pulsingMate = nil }
                return
            }
            playCheck(king: king, mate: mate)
        }
    }

    private func playCheck(king: Square, mate: Bool) {
        let position = model.position
        let checkers = Self.checkers(of: king, in: position)
        let dangerAtTop = position.sideToMove != model.orientation
        let power = theme.colors.ring
        switch checkStyle {
        case .matte:
            onCheckMark?(mate ? .mate(dangerAtTop: dangerAtTop) : .check(dangerAtTop: dangerAtTop))
            if mate {
                pulsingMate = nil
                mateHoldKey = position.key
            }
            return
        case .line:
            var longest = 0
            for checker in checkers {
                let line = Self.line(from: checker, to: king, in: position)
                longest = max(longest, line.count)
                for (index, square) in line.enumerated() {
                    let t = line.count > 1 ? Double(index) / Double(line.count - 1) : 1
                    flash(square, toward: CheckInk.blend(power, CheckInk.danger, t), beat: .sweep,
                          delay: reduceMotion ? 0 : Double(index) * Motion.beat, holds: mate && square == king)
                }
            }
            if mate { handOff(after: Double(max(0, longest - 1)) * Motion.beat + Beat.sweep.duration) }
        case .squares:
            flash(king, toward: CheckInk.danger, beat: mate ? .single : .double, delay: 0, holds: mate)
            for checker in checkers { flash(checker, toward: power, beat: .single, delay: 0, holds: false) }
            if mate { handOff(after: (mate ? Beat.single : Beat.double).duration) }
        }
    }

    /// The pulse ends at the hold's opacity, so the standing layer takes over from it without a seam.
    private func handOff(after delay: Double) {
        _ = after(reduceMotion ? 1.0 : delay) { [weak self] in
            guard let self else { return }
            pulsingMate = nil
            holdMate(animated: false)
        }
    }

    private func flash(_ square: Square, toward color: SRGB, beat: Beat, delay: Double, holds: Bool) {
        let tile = QuietLayer()
        tile.name = Self.flashName
        tile.frame = stage.up(geometry.rect(square))
        tile.backgroundColor = tone(square, toward: color).cgColor()
        tile.opacity = holds ? Self.mateHoldOpacity : 0
        stage.card.addSublayer(tile)
        let end: Float = holds ? Self.mateHoldOpacity : 0
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        if reduceMotion {
            pulse.values = [0, 1, 1, end]
            pulse.keyTimes = [0, 0.12, 0.88, 1]
            pulse.duration = 1.0
        } else {
            pulse.values = beat.values + [end]
            pulse.keyTimes = beat.keyTimes
            pulse.duration = beat.duration
            pulse.timingFunction = CAMediaTimingFunction(
                controlPoints: Motion.markCurve.x1, Motion.markCurve.y1, Motion.markCurve.x2, Motion.markCurve.y2)
        }
        pulse.beginTime = CACurrentMediaTime() + delay
        pulse.fillMode = .both
        pulse.isRemovedOnCompletion = false
        tile.add(pulse, forKey: "pulse")
        guard !holds else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + pulse.duration + 0.05) { [weak tile] in tile?.removeFromSuperlayer() }
    }

    /// A marked square swaps to the other square's luminance, so a piece on it keeps its contrast.
    private func tone(_ square: Square, toward color: SRGB) -> SRGB {
        theme.colors.tint(onLight: (square.file + square.rank) % 2 == 1, toward: color, share: 0.7)
    }

    /// Holds the mated king's square, or the matte, while the board shows the mate and analysis has not started.
    func holdMate(animated: Bool) {
        let mated = model.position.isCheckmate && mateShown && model.checkSquare != nil
        let key = mated ? model.position.key : nil
        if mated, pulsingMate == key { return }
        guard key != mateHoldKey else { return }
        releaseMateHold(animated: animated, style: checkStyle)
        mateHoldKey = key
        guard mated else { return }
        if checkStyle == .matte {
            onCheckMark?(.hold(dangerAtTop: model.position.sideToMove != model.orientation))
        } else {
            placeHoldLayer(fading: animated && !reduceMotion)
        }
    }

    func releaseMateHold(animated: Bool, style: CheckStyle) {
        guard mateHoldKey != nil else { return }
        mateHoldKey = nil
        if style == .matte { onCheckMark?(.clear) }
        for tile in stage.card.sublayers ?? [] where tile.name == Self.holdName || tile.name == Self.flashName {
            guard animated, !reduceMotion else {
                tile.removeFromSuperlayer()
                continue
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = tile.presentation()?.opacity ?? tile.opacity
            fade.toValue = 0
            fade.duration = Motion.markDuration
            tile.opacity = 0
            tile.add(fade, forKey: "release")
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.markDuration + 0.05) { [weak tile] in tile?.removeFromSuperlayer() }
        }
    }

    /// A restage rebuilds the field, so a held mate is laid back on top of it.
    func restoreMateHold() {
        guard mateHoldKey != nil, checkStyle != .matte, model.position.isCheckmate else { return }
        placeHoldLayer(fading: false)
    }

    private func placeHoldLayer(fading: Bool) {
        guard let king = model.checkSquare, geometry.q > 0 else { return }
        for tile in stage.card.sublayers ?? [] where tile.name == Self.holdName || tile.name == Self.flashName { tile.removeFromSuperlayer() }
        let tile = QuietLayer()
        tile.name = Self.holdName
        tile.frame = stage.up(geometry.rect(king))
        tile.backgroundColor = tone(king, toward: CheckInk.danger).cgColor()
        tile.opacity = Self.mateHoldOpacity
        stage.card.addSublayer(tile)
        guard fading else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = Self.mateHoldOpacity
        fade.duration = Motion.markDuration
        tile.add(fade, forKey: "hold")
    }

    func checkStyleChanged(from old: CheckStyle) {
        releaseMateHold(animated: false, style: old)
        holdMate(animated: false)
    }

    // The checking pieces, worked out from the squares, since the rules expose only whether the king is in check.

    static func checkers(of king: Square, in position: Position) -> [Square] {
        guard let target = position.piece(at: king) else { return [] }
        return position.pieces
            .filter { $0.value.side != target.side && attacks($0.value, from: $0.key, to: king, in: position) }
            .map(\.key)
            .sorted { ($0.file, $0.rank) < ($1.file, $1.rank) }
    }

    static func attacks(_ piece: Piece, from: Square, to: Square, in position: Position) -> Bool {
        let df = to.file - from.file, dr = to.rank - from.rank
        let diagonal = df != 0 && abs(df) == abs(dr)
        let straight = (df == 0) != (dr == 0)
        switch piece.kind {
        case .pawn: return abs(df) == 1 && dr == (piece.side == .white ? 1 : -1)
        case .knight: return (abs(df) == 1 && abs(dr) == 2) || (abs(df) == 2 && abs(dr) == 1)
        case .king: return max(abs(df), abs(dr)) == 1
        case .bishop: return diagonal && between(from, to).allSatisfy { position.piece(at: $0) == nil }
        case .rook: return straight && between(from, to).allSatisfy { position.piece(at: $0) == nil }
        case .queen: return (diagonal || straight) && between(from, to).allSatisfy { position.piece(at: $0) == nil }
        }
    }

    /// The squares strictly between two squares on one line.
    static func between(_ a: Square, _ b: Square) -> [Square] {
        let sf = (b.file - a.file).signum(), sr = (b.rank - a.rank).signum()
        var out: [Square] = []
        var file = a.file + sf, rank = a.rank + sr
        while (file, rank) != (b.file, b.rank), let square = Square(file: file, rank: rank) {
            out.append(square)
            file += sf
            rank += sr
        }
        return out
    }

    /// From the checking piece to the king: the whole line for a bishop, rook or queen, the two squares otherwise.
    static func line(from checker: Square, to king: Square, in position: Position) -> [Square] {
        switch position.piece(at: checker)?.kind {
        case .bishop, .rook, .queen: [checker] + between(checker, king) + [king]
        default: [checker, king]
        }
    }
}
