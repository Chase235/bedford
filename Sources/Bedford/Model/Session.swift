import AppKit
import AuthenticationServices
import Foundation
import Lichess
import Synchronization

public enum SessionState: Sendable, Hashable {
    /// `notice` says why, when it is not the player's own doing, such as a token that ended.
    case signedOut(notice: String?)
    case signingIn
    case signedIn(name: String)
    /// A token is held but Lichess did not answer, so the name is not known.
    case unreachable
}

/// What the system sheet hands back. The state Bedford sent comes back beside the one Lichess returned.
public struct SignInGrant: Sendable, Hashable {
    public var code: String
    public var verifier: String
    public var state: String
    public var expectedState: String

    public init(code: String, verifier: String, state: String, expectedState: String) {
        self.code = code
        self.verifier = verifier
        self.state = state
        self.expectedState = expectedState
    }
}

public enum SignInError: Error, Sendable, Hashable {
    /// The player closed the sheet.
    case cancelled
    case failed(String)
}

/// The system sheet and the redirect. Views start it and tests fake it.
public protocol SignInFlow: Sendable {
    func authorize(config: LichessConfig) async throws -> SignInGrant
}

/// The real flow. The system sheet is never opened in tests, and nothing here runs before there is a Lichess account.
@MainActor
public final class WebSignIn: NSObject, SignInFlow, ASWebAuthenticationPresentationContextProviding {
    private let anchor: @MainActor () -> ASPresentationAnchor?
    private var session: ASWebAuthenticationSession?

    public init(anchor: @escaping @MainActor () -> ASPresentationAnchor?) {
        self.anchor = anchor
    }

    public nonisolated func authorize(config: LichessConfig) async throws -> SignInGrant {
        try await run(config: config)
    }

    private func run(config: LichessConfig) async throws -> SignInGrant {
        let verifier = PKCE.randomVerifier()
        let state = PKCE.randomState()
        let url = PKCE.authorizeURL(config: config, challenge: PKCE.challenge(for: verifier), state: state)
        let scheme = URL(string: config.redirectURI)?.scheme ?? "app.bedford"
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let resume = OneResume(continuation)
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: scheme, completionHandler: Self.completion(resuming: resume))
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { resume(.failure(SignInError.failed("The sign-in sheet would not open."))) }
        }
        session = nil
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            let reason = items.first(where: { $0.name == "error" })?.value
            throw reason == "access_denied" ? SignInError.cancelled : SignInError.failed("Lichess did not give a code.")
        }
        return SignInGrant(
            code: code, verifier: verifier, state: items.first(where: { $0.name == "state" })?.value ?? "",
            expectedState: state
        )
    }

    /// The system calls this back on a queue of its own. A closure written inside `run` would be bound to the main
    /// actor, and Swift stops the app when such a closure runs anywhere else, so it is built here, bound to nothing.
    nonisolated static func completion(
        resuming continuation: CheckedContinuation<URL, any Error>
    ) -> @Sendable (URL?, (any Error)?) -> Void {
        completion(resuming: OneResume(continuation))
    }

    nonisolated static func completion(resuming resume: OneResume) -> @Sendable (URL?, (any Error)?) -> Void {
        { callback, error in
            if let error {
                let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                resume(.failure(cancelled ? SignInError.cancelled : SignInError.failed(error.localizedDescription)))
            } else if let callback {
                resume(.success(callback))
            } else {
                resume(.failure(SignInError.failed("Lichess sent nothing back. Try signing in again.")))
            }
        }
    }

    public nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor() ?? NSApp.keyWindow ?? ASPresentationAnchor() }
    }
}

/// A sheet that will not start may also call back, and a continuation resumed twice stops the app. Only the first counts.
final class OneResume: Sendable {
    private let held: Mutex<CheckedContinuation<URL, any Error>?>

    init(_ continuation: CheckedContinuation<URL, any Error>) { held = Mutex(continuation) }

    func callAsFunction(_ result: Result<URL, any Error>) {
        let first = held.withLock { held -> CheckedContinuation<URL, any Error>? in
            defer { held = nil }
            return held
        }
        first?.resume(with: result)
    }
}
