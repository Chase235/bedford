import Foundation
import Lichess
import Testing

@testable import BedfordApp

/// Sign-in opens Lichess in the player's own browser and finishes through the app.bedford return link. The system
/// sheet it replaced opened nothing in Chromium browsers (Kevin's test, 5 December 2026).
@MainActor
@Suite("Signing in through the browser")
struct BrowserSignInTests {
    final class Opened {
        var urls: [URL] = []
        var items: [String: String] {
            Dictionary(uniqueKeysWithValues: (URLComponents(url: urls[0], resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .map { ($0.name, $0.value ?? "") })
        }
    }

    @Test("Sign in opens Lichess's authorize page, and the return link finishes it with the matching verifier")
    func opensAndFinishes() async throws {
        let opened = Opened()
        let flow = WebSignIn(open: { opened.urls.append($0); return true })
        let signing = Task { try await flow.authorize(config: LichessConfig(), start: .signIn) }
        #expect(await eventually { !opened.urls.isEmpty })
        #expect(opened.urls.first?.host == "lichess.org" && opened.urls.first?.path == "/oauth")
        #expect(opened.items["signup"] == nil)
        let state = try #require(opened.items["state"])
        let challenge = try #require(opened.items["code_challenge"])
        #expect(await flow.deliver(URL(string: "app.bedford://oauth?code=c&state=\(state)")!))
        let grant = try await signing.value
        #expect(grant.code == "c" && grant.state == state && grant.expectedState == state)
        #expect(PKCE.challenge(for: grant.verifier) == challenge)
    }

    @Test("Create an account opens the same page with Lichess's sign-up switch")
    func createAccount() async throws {
        let opened = Opened()
        let flow = WebSignIn(open: { opened.urls.append($0); return true })
        let signing = Task { try await flow.authorize(config: LichessConfig(), start: .createAccount) }
        #expect(await eventually { !opened.urls.isEmpty })
        #expect(opened.items["signup"] == "true")
        await flow.cancel()
        await #expect(throws: SignInError.cancelled) { _ = try await signing.value }
    }

    @Test("A browser that will not open ends the sign-in and says so")
    func browserRefuses() async {
        let flow = WebSignIn(open: { _ in false })
        await #expect(throws: SignInError.failed("The Lichess page would not open.")) {
            _ = try await flow.authorize(config: LichessConfig(), start: .signIn)
        }
    }

    @Test("A link for another sign-in is refused, and one after Cancel finishes nothing")
    func strangerAndLate() async throws {
        let opened = Opened()
        let flow = WebSignIn(open: { opened.urls.append($0); return true })
        let signing = Task { try await flow.authorize(config: LichessConfig(), start: .signIn) }
        #expect(await eventually { !opened.urls.isEmpty })
        let state = try #require(opened.items["state"])
        #expect(!(await flow.deliver(URL(string: "app.bedford://oauth?code=c&state=other")!)))
        await flow.cancel()
        await #expect(throws: SignInError.cancelled) { _ = try await signing.value }
        #expect(!(await flow.deliver(URL(string: "app.bedford://oauth?code=c&state=\(state)")!)))
    }
}
