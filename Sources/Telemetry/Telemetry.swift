import Foundation
import Game
import PostHog

/// Bedford's product analytics, shared by the iPhone and the Mac. Every event Bedford sends is named in `Event`,
/// and state/analytics-plan.md is the contract: no autocapture, no email, no Lichess token, no chat text, and no
/// position or move from a game in progress.
public enum Telemetry {
    /// Bedford's PostHog project: US Cloud, project 787550, in the Bedford organization. The project token is
    /// PostHog's public write-only key, compiled into every client by design.
    static let projectToken = "phc_pJkmh6vYuDc3g9X7BtS5NrUU2GwXhGroQ2HwPyKoovyW"
    static let host = "https://us.i.posthog.com"
    static let sharingKey = "shareUsage"

    nonisolated(unsafe) private static var started = false
    nonisolated(unsafe) private static var platform: Platform?

    public enum Platform: String { case iphone, mac }

    /// Call once at launch. Screenshot, demo and test runs never call it, so they send nothing.
    public static func start(platform: Platform, defaults: UserDefaults = .standard) {
        Self.platform = platform
        // With sharing off the SDK is never set up, because it asks PostHog for its settings as soon as it is.
        guard !started, sharing(defaults) else { return }
        started = true
        let config = PostHogConfig(projectToken: projectToken, host: host)
        config.captureApplicationLifecycleEvents = false
        config.captureScreenViews = false
        config.enableSwizzling = false
        #if os(iOS)
        config.surveys = false
        // Session replay for the first testers, Chase's call on 3 December. SwiftUI draws no UIKit wireframe, so the
        // replay is screenshots; text fields stay masked. Replay needs swizzling, which stays off on the Mac.
        config.enableSwizzling = true
        config.sessionReplay = true
        config.sessionReplayConfig.screenshotMode = true
        config.sessionReplayConfig.maskAllTextInputs = true
        config.sessionReplayConfig.maskAllImages = false
        #endif
        config.preloadFeatureFlags = false
        config.personProfiles = .identifiedOnly
        config.errorTrackingConfig.autoCapture = true
        PostHogSDK.shared.setup(config)
        if PostHogSDK.shared.isOptOut() { PostHogSDK.shared.optIn() }
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        PostHogSDK.shared.register(["platform": platform.rawValue, "build": build])

        let firstKey = "telemetryOpenedBefore"
        let first = !defaults.bool(forKey: firstKey)
        defaults.set(true, forKey: firstKey)
        capture(.appOpened(first: first))
    }

    /// Settings, "Share usage with Bedford". On by default; off stops capture and identification on this device.
    public static func sharing(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: sharingKey) as? Bool ?? true
    }

    public static func setSharing(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: sharingKey)
        guard started else {
            if on, let platform { start(platform: platform, defaults: defaults) }
            return
        }
        if on { PostHogSDK.shared.optIn() } else { PostHogSDK.shared.optOut() }
    }

    /// A screen the player moved to, as PostHog's own screen event, so paths and funnels read the app's flow.
    public static func screen(_ name: String) {
        guard started else { return }
        PostHogSDK.shared.screen(name)
    }

    public static func capture(_ event: Event) {
        guard started else { return }
        PostHogSDK.shared.capture(event.name, properties: event.properties)
    }

    /// The Bedford user id is the distinct id, on the device and on the server.
    public static func identify(userId: String) {
        guard started, PostHogSDK.shared.getDistinctId() != userId else { return }
        PostHogSDK.shared.identify(userId)
    }

    public static func reset() {
        guard started else { return }
        PostHogSDK.shared.reset()
    }

    /// A failure worth fixing, never one the player chose (a cancelled sheet is not an error).
    public static func capture(error: Error, during step: String) {
        guard started else { return }
        PostHogSDK.shared.captureException(error, properties: ["step": step])
    }
}

extension Telemetry {
    public enum SignInProvider: String { case apple, github, lichess, google }

    /// Where the Attach Lichess screen was shown.
    public enum AttachPlace: String { case onboarding, settings, firstLichessGame = "first_lichess_game" }

    public enum GameKind: String {
        case lichessCorrespondence = "lichess_correspondence"
        case lichessRealtime = "lichess_realtime"
        case lichessAI = "lichess_ai"
        case bot, native
        case passAndPlay = "pass_and_play"
    }

    public enum Event {
        case appOpened(first: Bool)
        case signinViewed
        case signinCompleted(provider: SignInProvider)
        /// The Mac's Lichess sign-in: started, and how a wait that did not complete ended (cancelled, failed, late_link).
        case signinStarted(provider: SignInProvider)
        case signinEnded(outcome: String)
        /// The Mac's signed-out home: which way the player took (sign_in, create_account, computer, watch).
        case signedOutChoice(choice: String)
        case lichessAttachViewed(place: AttachPlace)
        case lichessAttachSkipped(place: AttachPlace)
        case gameStarted(kind: GameKind)
        case gameFinished(kind: GameKind, result: String, plies: Int)
        case puzzleSolved(rating: Int, change: Int)
        case puzzleMissed(rating: Int, change: Int)
        case watchGameOpened(gameId: String)
        case settingChanged(name: String, value: String)
        /// Three clicks or more in one spot within a second: a control that did not answer.
        case rageClick(view: String)
        /// A move the board or Lichess turned down.
        case moveRefused(surface: String)
        /// Words the app put in front of the player because something went wrong or changed. Only a key from a closed
        /// set leaves the device: notices can carry other players' names and Lichess's own error text.
        case noticeShown(text: String)

        var name: String {
            switch self {
            case .appOpened: "app_opened"
            case .signinViewed: "signin_viewed"
            case .signinCompleted: "signin_completed"
            case .signinStarted: "signin_started"
            case .signinEnded: "signin_ended"
            case .signedOutChoice: "signed_out_choice"
            case .lichessAttachViewed: "lichess_attach_viewed"
            case .lichessAttachSkipped: "lichess_attach_skipped"
            case .gameStarted: "game_started"
            case .gameFinished: "game_finished"
            case .puzzleSolved: "puzzle_solved"
            case .puzzleMissed: "puzzle_missed"
            case .watchGameOpened: "watch_game_opened"
            case .settingChanged: "setting_changed"
            case .rageClick: "rage_click"
            case .moveRefused: "move_refused"
            case .noticeShown: "notice_shown"
            }
        }

        var properties: [String: Any] {
            switch self {
            case .appOpened(let first): ["first": first]
            case .signinViewed: [:]
            case .signinCompleted(let provider), .signinStarted(let provider): ["provider": provider.rawValue]
            case .signinEnded(let outcome): ["outcome": outcome]
            case .signedOutChoice(let choice): ["choice": choice]
            case .lichessAttachViewed(let place), .lichessAttachSkipped(let place): ["where": place.rawValue]
            case .gameStarted(let kind): ["kind": kind.rawValue]
            case .gameFinished(let kind, let result, let plies): ["kind": kind.rawValue, "result": result, "plies": plies]
            case .puzzleSolved(let rating, let change), .puzzleMissed(let rating, let change):
                ["rating_band": rating / 100 * 100, "rating_change": change]
            case .watchGameOpened(let gameId): ["game_id": gameId]
            case .settingChanged(let name, let value): ["name": name, "value": value]
            case .rageClick(let view): ["view": view]
            case .moveRefused(let surface): ["surface": surface]
            case .noticeShown(let text): ["key": Telemetry.noticeKey(text)]
            }
        }
    }
}

extension Telemetry {
    /// First match wins. Anything unmatched, Lichess's own refusals included, is `other`.
    private static let noticeKeys: [(key: String, phrases: [String])] = [
        ("challenge_declined", ["declined your challenge"]),
        ("opponent_left", ["left the game", "a win can be claimed"]),
        ("keychain", ["keychain"]),
        ("signed_out", ["sign-in has ended", "signed out", "sign in again"]),
        ("rate_limited", ["asked bedford to wait"]),
        ("connection_lost", ["connection to lichess dropped", "connection to this game was lost"]),
        ("unreachable", ["could not reach lichess"]),
        ("lock_closed", ["is closed"]),
        ("evaluation", ["evaluat"]),
        ("unplayable_game", ["cannot play this game", "standard chess only"]),
        ("unreadable", ["could not read", "cannot read", "could not be read"]),
        ("notifications_off", ["notifications are off"]),
        ("lichess_refused", ["lichess refused that"]),
    ]

    static func noticeKey(_ text: String) -> String {
        let text = text.lowercased()
        return noticeKeys.first { $0.phrases.contains(where: text.contains) }?.key ?? "other"
    }
}

extension Telemetry.Event {
    /// A finished game as the plan counts it. `bot` marks a game against the engine on this device.
    public static func finished(_ snapshot: GameSnapshot, bot: Bool = false) -> Telemetry.Event {
        let ai = snapshot.players.values.contains { $0.name.hasPrefix("Lichess AI") }
        let kind: Telemetry.GameKind = switch snapshot.kind {
        case .local: bot ? .bot : .passAndPlay
        case .correspondence: ai ? .lichessAI : .lichessCorrespondence
        case .realTime: ai ? .lichessAI : .lichessRealtime
        }
        let twoPlayers = snapshot.kind == .local && !bot
        let result: String = switch snapshot.result?.outcome {
        case .win(let side): twoPlayers ? (side == .white ? "white" : "black") : (side == snapshot.playerSide ? "win" : "loss")
        case .draw: "draw"
        case .aborted, nil: "aborted"
        }
        return .gameFinished(kind: kind, result: result, plies: snapshot.moves.count)
    }
}
