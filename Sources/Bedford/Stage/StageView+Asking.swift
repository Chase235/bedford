import Rules

extension StageView {
    /// The question for an action a tap confirms, with the word on its button. Resign, abort and a claim hold instead.
    func tapQuestion(_ kind: GameActionKind) -> (question: String, yes: String)? {
        switch kind {
        case .offerDraw: (AskWords.offerDraw(to: model.askedName), "Offer")
        case .askTakeback: (AskWords.askTakeback(of: model.askedName), "Ask")
        default: nil
        }
    }

    /// A draw offer or a takeback request that came from the menu, the palette or the foot of Moves.
    func takeAskRequest() {
        guard model.askRequest != nil, let kind = model.takeAskRequest(), case .game = model.surface else { return }
        pendingAsk = kind
    }
}
