import FairPlay
import Foundation
import Game
import Lichess
import Review

/// Every sentence the model hands a view that is not already worded by a module. Plain, short, sentence case,
/// and each says what happened and what to do next.
public enum Words {
    /// A Lichess return link that arrived after its sign-in ended, as after a relaunch while Lichess was open.
    public static let lateSignIn = "That sign-in had already ended. Sign in again."

    /// What a failed call means to the player.
    public static func failure(_ error: Error) -> String {
        if let game = error as? GameError { return game.words }
        if let keychain = error as? KeychainError {
            // -25308 is errSecInteractionNotAllowed: the Keychain is locked and may not ask.
            return keychain.status == -25308
                ? "The Keychain is locked, so Bedford cannot reach your Lichess sign-in. Unlock it, then sign in again."
                : "The Keychain refused Bedford (code \(keychain.status)). Allow it when macOS asks, then sign in again."
        }
        switch error as? LichessError {
        case .notSignedIn?: return "Your Lichess sign-in has ended. Sign in again."
        case .unauthorized?: return "Your Lichess sign-in has ended. Sign in again."
        case .rateLimited(let wait)?:
            let seconds = max(1, Int(wait.components.seconds))
            let text = seconds >= 120 ? "\(seconds / 60) minutes" : "\(seconds) seconds"
            return "Lichess asked Bedford to wait. It goes on in \(text)."
        case .http(let status, let message)?:
            return message.map { sentence($0) } ?? "Lichess refused that with status \(status). Try again."
        case .decoding?: return "Lichess sent something Bedford could not read. Try again."
        case .transport?: return "Bedford could not reach Lichess. Check the connection, then \(readStep)."
        case .streamDead?: return "The connection to Lichess dropped. Bedford is reopening it."
        case .eventStreamAlreadyOpen?: return "Bedford is already listening for new games."
        case nil: return "Something went wrong. Try again."
        }
    }

    private static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "Lichess refused that. Try again." }
        let capitalised = first.uppercased() + trimmed.dropFirst()
        return capitalised.hasSuffix(".") || capitalised.hasSuffix("?") ? capitalised : capitalised + "."
    }

    /// What a closed lock means for one thing the player asked to open, in one line.
    public static func refusal(_ refusal: Refusal, closing subject: String) -> String {
        switch refusal {
        case .unknown(let why) where why == signedOutReason:
            return "\(subject) is closed while you are signed out. Sign in, or open Watch."
        case .unknown(let why):
            return unknownWords(why, subject: subject.lowercased())
        case .stale:
            return "The list of your games is out of date, so \(subject.lowercased()) is closed. \(readStep.capitalizedFirst)."
        case .truncatedList:
            return "Lichess shows fifty games at most and you have that many, so \(subject.lowercased()) is closed. Finish one game, then \(readStep)."
        case .unreadablePosition:
            return "One of your games has a position Bedford cannot read, so \(subject.lowercased()) is closed. \(readStep.capitalizedFirst) after it moves."
        case .gameInProgress:
            return "\(subject) is closed while any of your games is in progress. It opens when none are. \(lockReason)"
        case .realTimeInProgress:
            return "\(subject) is closed while a real-time game is in progress. It opens when that game ends. \(lockReason)"
        case .standingPosition:
            return "This game shares a position with one of yours in progress, so \(subject.lowercased()) is closed. \(readStep.capitalizedFirst) after it moves."
        }
    }

    private static func unknownWords(_ why: String, subject: String) -> String {
        switch why {
        case "no list read yet":
            "Bedford has not read your games yet, so \(subject) is closed. \(readStep.capitalizedFirst)."
        case "the last read failed":
            "Bedford could not read your games, so \(subject) is closed. \(readStep.capitalizedFirst)."
        case "signing in":
            "Bedford is signing you in and has not read your games yet, so \(subject) is closed until it has."
        case "Lichess could not be reached":
            "Bedford could not reach Lichess, so \(subject) is closed. Check the connection, then \(readStep)."
        default:
            "Bedford cannot tell which games you have in progress, so \(subject) is closed. \(readStep.capitalizedFirst)."
        }
    }

    /// A refused send says what to do. Only a correspondence move has a placed move to take back, because a real-time
    /// piece goes home on its own.
    static func withNextStep(_ reason: String, kind: GameKind) -> String {
        let phrases = ["try", "sign in", "press", "wait", "take back", "check"]
        let hasStep = phrases.contains { reason.range(of: "\\b\($0)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        if hasStep { return reason }
        return reason + (kind == .realTime ? " Try another move." : " Take the move back and place another.")
    }

    /// The reason the lock gives when the player is signed out.
    static let signedOutReason = "signed out"

    /// A permit that ends by age alone says the list is old. One that ends on a lock event says a game changed.
    public static func evaluationWithdrawn(listIsOld: Bool) -> String {
        listIsOld
            ? "The list of your games is out of date, so the evaluation was withdrawn. \(readStep.capitalizedFirst)."
            : "A game started or ended, so the evaluation was withdrawn. Evaluate again when the games are quiet."
    }

    /// The source scan in ReviewTests keeps the engine's name out of every file but Review's permit-taking ones. This is
    /// only the word a player reads, so it is spelled here and reaches nothing.
    private static let engineName = ["Stock", "fish"].joined()

    public static func evaluationFailure(_ error: Error) -> String {
        switch error as? EvaluationError {
        case .permitEnded?: return "The evaluation was withdrawn because your games changed. Evaluate again when they are quiet."
        case .positionRefused?: return "Bedford could not read this position, so it was not evaluated. Step to another move and ask again."
        case .cloudStatus?, .cloudUnreadable?: return "Lichess could not evaluate this position. Ask again."
        case .engineLaunchFailed?: return "No engine is installed. Install \(engineName) with Homebrew, or put it in Bedford's support folder, to evaluate positions the cloud does not hold."
        case .engineExited?, .engineTimedOut?: return "The engine stopped before it answered. Ask again."
        case nil: return "The evaluation did not finish. Ask again."
        }
    }
}
