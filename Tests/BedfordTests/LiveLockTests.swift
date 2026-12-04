import FairPlay
import Foundation
import Testing

@testable import BedfordApp

@MainActor
@Suite("The live lock")
struct LiveLockTests {
    @Test("The live app's lock is the position lock and no flag reaches it")
    func liveIsNotReachable() async throws {
        #expect(LockSettings.policy == .position)

        let live = AppModel.live()
        #expect(!live.isDemo)
        #expect(await live.lock.policy == .position)
        #expect(live.services.lockPolicy == .position)

        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Bedford")
        let live_ = try String(contentsOf: sources.appendingPathComponent("Model/AppModel+Commands.swift"), encoding: .utf8)
        #expect(live_.contains("public static func live() -> AppModel {"))
        #expect(live_.contains("let lock = FairPlayLock(policy: LockSettings.policy)"))
        let settings = try String(contentsOf: sources.appendingPathComponent("Model/Services.swift"), encoding: .utf8)
        #expect(settings.contains("static let policy = LockPolicy.position"))
    }
}
