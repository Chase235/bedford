import AuthenticationServices
import Foundation
import Testing

@testable import BedfordApp

/// The system sheet answers on a queue of its own. The first live sign-in stopped the app there, because the
/// callback was bound to the main actor.
@Suite("The sign-in callback")
struct SignInCallbackTests {
    private func answer(_ url: URL?, _ error: (any Error)?) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let completion = WebSignIn.completion(resuming: continuation)
            DispatchQueue.global(qos: .userInitiated).async { completion(url, error) }
        }
    }

    @Test("Called off the main thread with the redirect, it hands the URL back")
    func redirect() async throws {
        let url = try #require(URL(string: "app.bedford://oauth?code=abc&state=xyz"))
        #expect(try await answer(url, nil) == url)
    }

    @Test("Called off the main thread with a cancel, it reports the sheet as closed")
    func cancelled() async {
        let cancel = ASWebAuthenticationSessionError(.canceledLogin)
        await #expect(throws: SignInError.cancelled) { _ = try await answer(nil, cancel) }
    }

    @Test("Called off the main thread with nothing, it says so")
    func nothing() async {
        await #expect(throws: SignInError.failed("Lichess sent nothing back. Try signing in again.")) {
            _ = try await answer(nil, nil)
        }
    }
}
