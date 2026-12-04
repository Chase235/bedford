import AppKit

extension RecordFootPlan {
    static let copyTitle = "Copy full notation"
    static let keepTitle = "Keep"
    static let keptTitle = "Kept"
    static let reviewHint = "Arrows step."
    static let reviewHintMarked = "Arrows step. Option-Arrows jump to a mistake."

    /// Only Review and Watch, which hold a finished game under a viewing permit. A game in play has no such button,
    /// because its position must not leave the app.
    var copiesGame: Bool { mode == .review || mode == .watch }

    /// Keep sits beside Copy game and only while the open game can be kept.
    var keepsGame: Bool { copiesGame && keep != nil }

    /// The faint line under Evaluate and Analyse. It says where the marks lead once a pass has made them.
    var reviewHint: String? {
        guard mode == .review else { return nil }
        return depth?.markedPlies.isEmpty == false ? Self.reviewHintMarked : Self.reviewHint
    }
}

extension RecordFootView {
    /// Keep and Copy game sit at the right end of the foot's first row. When they do not fit they take the row under, at
    /// the left, and the height it adds is returned. A short foot cannot spare that row: Keep stays on the first row if
    /// it fits there, and what does not fit waits, as Copy game does in Review. Both keep their commands.
    func placeCopyGame(after used: CGFloat, y: CGFloat, pad: CGFloat, inner: CGFloat, placing: Bool) -> CGFloat {
        guard plan.copiesGame else { return 0 }
        let inset = RecordMetrics.footButtonInset
        let gap = RecordMetrics.buttonGap
        let width = ceil(copyGame.intrinsicWidth(padding: inset))
        let keepWidth = plan.keepsGame ? ceil(keepGame.intrinsicWidth(padding: inset)) : 0
        let together = width + (keepWidth > 0 ? keepWidth + gap : 0)
        let right = pad + inner + inset
        let fits = used + gap + together <= right
        let keepFits = plan.keepsGame && used + gap + keepWidth <= right
        // In Review a button that needs its own row waits: the foot is already the loudest, and Copy game keeps its command.
        let waits = !fits && (isCompact || plan.mode == .review) && !(plan.keepsGame && !isCompact)
        let keepWaits = waits && !keepFits
        if placing {
            copyGame.isHidden = waits
            keepGame.isHidden = !plan.keepsGame || keepWaits
        }
        if waits {
            if placing, keepFits { keepGame.frame = CGRect(x: right - keepWidth, y: y, width: keepWidth, height: RecordMetrics.buttonHeight) }
            return 0
        }
        let drop = fits ? 0 : RecordMetrics.buttonHeight + gap
        if placing {
            let left = fits ? right - together : pad - inset
            copyGame.frame = CGRect(x: left + (together - width), y: y + drop, width: width, height: RecordMetrics.buttonHeight)
            keepGame.frame = CGRect(x: left, y: y + drop, width: keepWidth, height: RecordMetrics.buttonHeight)
        }
        return drop
    }
}
