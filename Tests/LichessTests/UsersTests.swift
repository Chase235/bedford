import Foundation
import Lichess
import Testing

@Suite("Public data of a player")
struct UsersTests {
    @Test("The public data decodes from the spec's example, with the ratings by speed and the counts")
    func profileDecodes() throws {
        let user = try Fixture.decode(UserProfile.self, "user-public")
        #expect(user.id == "mary")
        #expect(user.username == "Mary")
        #expect(user.title == nil)
        #expect(user.perfs?["correspondence"]?.rating == 987)
        #expect(user.perfs?["correspondence"]?.prov == true)
        #expect(user.perfs?["rapid"]?.rating == 1028)
        #expect(user.perfs?["storm"]?.rating == nil)
        #expect(user.count?.all == 7042)
        #expect(user.createdAt == 1_791_291_363_230)
        #expect(user.seenAt == 1_792_197_070_848)
    }

    @Test("A status leaves online out when the player is away")
    func statusDecodes() throws {
        let found = try Fixture.decode([UserStatus].self, "users-status")
        #expect(found.count == 2)
        #expect(found[0].online == nil)
        #expect(found[1].online == true)
        #expect(found[1].title == "WNM")
    }

    @Test("The crosstable gives each player's score by id, whatever the case of the name")
    func crosstableDecodes() throws {
        let table = try Fixture.decode(Crosstable.self, "crosstable")
        #expect(table.nbGames == 1213)
        #expect(table.score(of: "DrNykterstein") == 753.5)
        #expect(table.score(of: "rebeccaharris") == 459.5)
        #expect(table.score(of: "nobody") == nil)
    }

    @Test("The three reads go to their paths on lichess.org, as GET, with the name escaped")
    func paths() async throws {
        let transport = FakeTransport()
        let (client, _) = makeClient(transport)

        await transport.reply { _ in .json("user-public") }
        #expect(try await client.user("Mary").username == "Mary")
        var request = await transport.requests.last!
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://lichess.org/api/user/Mary")

        await transport.reply { _ in .json("users-status") }
        #expect(try await client.status(of: "Mary")?.id == "mary")
        request = await transport.requests.last!
        #expect(request.url?.absoluteString == "https://lichess.org/api/users/status?ids=mary")

        await transport.reply { _ in .json("crosstable") }
        #expect(try await client.crosstable("demo", "A/B").nbGames == 1213)
        request = await transport.requests.last!
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://lichess.org/api/crosstable/demo/A%2FB")
    }

    @Test("A status with no such player is nil, not a failure")
    func noSuchPlayer() async throws {
        let transport = FakeTransport()
        await transport.reply { _ in .text("[]") }
        let (client, _) = makeClient(transport)
        #expect(try await client.status(of: "ghost") == nil)
    }
}
