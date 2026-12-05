import AppKit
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

/// What the return link carries. The state Bedford sent comes back beside the one Lichess returned.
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

    /// Reads the link Lichess sends back. A player who refused on the Lichess page counts as a cancel.
    public init(link: URL, verifier: String, expectedState: String) throws {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            let reason = items.first(where: { $0.name == "error" })?.value
            throw reason == "access_denied" ? SignInError.cancelled : SignInError.failed("Lichess did not give a code.")
        }
        self.init(
            code: code, verifier: verifier, state: items.first(where: { $0.name == "state" })?.value ?? "",
            expectedState: expectedState)
    }
}

public enum SignInError: Error, Sendable, Hashable {
    /// The player cancelled, in Bedford or on the Lichess page.
    case cancelled
    case failed(String)
}

/// Where the Lichess page opens: its sign-in, or its sign-up form for a player with no account yet.
public enum SignInStart: Sendable, Hashable {
    case signIn, createAccount
}

/// The Lichess page and its return link. Views start it and tests fake it.
public protocol SignInFlow: Sendable {
    func authorize(config: LichessConfig) async throws -> SignInGrant
    func authorize(config: LichessConfig, start: SignInStart) async throws -> SignInGrant
    /// Ends a sign-in that is waiting.
    func cancel() async
    /// The return link, which reaches the app through `application(_:open:)`. True when it belonged to the sign-in in
    /// progress and finished it.
    func deliver(_ link: URL) async -> Bool
}

extension SignInFlow {
    public func authorize(config: LichessConfig, start: SignInStart) async throws -> SignInGrant {
        try await authorize(config: config)
    }
    public func cancel() async {}
    public func deliver(_ link: URL) async -> Bool { false }
}

/// One sign-in in progress: the state it sent, and the way back to the code waiting on Lichess.
final class SignInWait: Sendable {
    let state: String
    let scheme: String
    private let resume: OneResume

    init(state: String, scheme: String, resume: OneResume) {
        self.state = state
        self.scheme = scheme
        self.resume = resume
    }

    /// Only a link on the app's scheme that carries this sign-in's state counts.
    func deliver(_ link: URL) -> Bool {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard link.scheme == scheme, items.first(where: { $0.name == "state" })?.value == state else { return false }
        resume(.success(link))
        return true
    }

    func cancel() { resume(.failure(SignInError.cancelled)) }
}

/// The real flow: Lichess's authorize page in the player's own browser, finished by the app.bedford return link that
/// reaches the app through `application(_:open:)` and `deliver`. The system sheet this replaced handed the page to a
/// Chromium default browser that never opened it (5 December 2026). Tests hand in `open`; the app opens the browser.
@MainActor
public final class WebSignIn: SignInFlow {
    private let open: @MainActor (URL) -> Bool
    private var wait: SignInWait?

    public init(open: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.open = open
    }

    public nonisolated func authorize(config: LichessConfig) async throws -> SignInGrant {
        try await run(config: config, start: .signIn)
    }

    public nonisolated func authorize(config: LichessConfig, start: SignInStart) async throws -> SignInGrant {
        try await run(config: config, start: start)
    }

    private func run(config: LichessConfig, start: SignInStart) async throws -> SignInGrant {
        let verifier = PKCE.randomVerifier()
        let state = PKCE.randomState()
        let url = PKCE.authorizeURL(
            config: config, challenge: PKCE.challenge(for: verifier), state: state, signup: start == .createAccount)
        let scheme = URL(string: config.redirectURI)?.scheme ?? "app.bedford"
        defer { wait = nil }
        let link: URL = try await withCheckedThrowingContinuation { continuation in
            let resume = OneResume(continuation)
            wait = SignInWait(state: state, scheme: scheme, resume: resume)
            if !open(url) { resume(.failure(SignInError.failed("The Lichess page would not open."))) }
        }
        return try SignInGrant(link: link, verifier: verifier, expectedState: state)
    }

    public nonisolated func cancel() async {
        await MainActor.run { wait?.cancel() }
    }

    public nonisolated func deliver(_ link: URL) async -> Bool {
        await MainActor.run { wait?.deliver(link) ?? false }
    }
}

/// A wait can be answered twice (a return link and a cancel), and a continuation resumed twice stops the app. Only the
/// first counts.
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
