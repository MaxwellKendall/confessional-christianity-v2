import Foundation
import Testing
@testable import DomainKit

/// TKL-1257: between Apple's sheet closing and the sign-in being confirmed there is one network
/// round trip, the studio's appleStart exchange. The name write happens after the confirmation,
/// and a failed write keeps the name for the next launch.

private final class Recorder: @unchecked Sendable {
    let lock = NSLock()
    private var _events: [String] = []
    var events: [String] { lock.withLock { _events } }
    func record(_ event: String) { lock.withLock { _events.append(event) } }
}

private final class FakeBackend: FreshSignInBackend, @unchecked Sendable {
    struct AlreadySignedIn: Error {}
    let recorder: Recorder
    var signedIn: Bool
    init(recorder: Recorder, signedIn: Bool = false) {
        self.recorder = recorder
        self.signedIn = signedIn
    }
    func hasSession() async -> Bool { signedIn }
    func signOut() async throws { recorder.record("signOut"); signedIn = false }
    func refusesForLiveSession(_ error: Error) -> Bool { error is AlreadySignedIn }
    func sendCode(to email: String) async throws { recorder.record("sendCode") }
    func signInWithApple(_ proof: String) async throws {
        recorder.record("apple")
        if signedIn { throw AlreadySignedIn() }
        signedIn = true
    }
    func signInWithGoogle() async throws { recorder.record("google") }
}

private final class Memory: KeyValueStore, @unchecked Sendable {
    var values: [String: String] = [:]
    func string(forKey key: String) -> String? { values[key] }
    func set(_ value: String?, forKey key: String) { values[key] = value }
}

private struct WriteFailed: Error {}

@Suite struct AppleSignInTests {
    /// From a guest: appleStart, then the confirmation. No sign-out, no attribute write before it.
    @Test func aGuestSignInConfirmsAfterOneCallAndWritesTheNameAfter() async throws {
        let recorder = Recorder()
        let backend = FakeBackend(recorder: recorder)
        let names = PendingAppleName(store: Memory())
        let nameSave = try await AppleSignIn.run(
            "token", on: backend, name: "Anna Smith", names: names,
            confirm: { recorder.record("confirmed") },
            writeName: { recorder.record("writeName:\($0)") })
        #expect(Array(recorder.events.prefix(2)) == ["apple", "confirmed"])
        await nameSave.value
        #expect(recorder.events == ["apple", "confirmed", "writeName:Anna Smith"])
        #expect(names.value == nil)
    }

    /// TKL-1252 guarantee: a live session is still signed out first.
    @Test func aLiveSessionIsSignedOutBeforeAppleStart() async throws {
        let recorder = Recorder()
        let backend = FakeBackend(recorder: recorder, signedIn: true)
        let names = PendingAppleName(store: Memory())
        let nameSave = try await AppleSignIn.run(
            "token", on: backend, name: nil, names: names,
            confirm: { recorder.record("confirmed") }, writeName: { recorder.record("writeName:\($0)") })
        await nameSave.value
        #expect(recorder.events == ["signOut", "apple", "confirmed"])
    }

    /// A slow name write never holds the confirmation.
    @Test func aSlowNameWriteDoesNotHoldTheConfirmation() async throws {
        let recorder = Recorder()
        let names = PendingAppleName(store: Memory())
        let nameSave = try await AppleSignIn.run(
            "token", on: FakeBackend(recorder: recorder), name: "Anna", names: names,
            confirm: { recorder.record("confirmed") },
            writeName: { _ in
                try await Task.sleep(for: .seconds(30))
                recorder.record("writeName")
            })
        #expect(recorder.events == ["apple", "confirmed"])
        nameSave.cancel()
    }

    /// The write fails: the name stays kept, so the next launch's `restore` saves it.
    @Test func aFailedNameWriteKeepsTheName() async throws {
        let recorder = Recorder()
        let store = Memory()
        let names = PendingAppleName(store: store)
        let nameSave = try await AppleSignIn.run(
            "token", on: FakeBackend(recorder: recorder), name: "Anna Smith", names: names,
            confirm: { recorder.record("confirmed") }, writeName: { _ in throw WriteFailed() })
        await nameSave.value
        #expect(recorder.events == ["apple", "confirmed"])
        // A relaunch reads the same store.
        #expect(PendingAppleName(store: store).value == "Anna Smith")
        await PendingAppleName(store: store).save { recorder.record("writeName:\($0)") }
        #expect(PendingAppleName(store: store).value == nil)
        #expect(recorder.events.last == "writeName:Anna Smith")
    }

    /// A failed appleStart confirms nothing and writes nothing; Apple's name is not kept.
    @Test func aFailedSignInConfirmsNothing() async {
        struct Down: Error {}
        final class Failing: FreshSignInBackend, @unchecked Sendable {
            func hasSession() async -> Bool { false }
            func signOut() async throws {}
            func refusesForLiveSession(_ error: Error) -> Bool { false }
            func sendCode(to email: String) async throws {}
            func signInWithApple(_ proof: String) async throws { throw Down() }
            func signInWithGoogle() async throws {}
        }
        let recorder = Recorder()
        let names = PendingAppleName(store: Memory())
        await #expect(throws: Down.self) {
            _ = try await AppleSignIn.run(
                "token", on: Failing(), name: "Anna", names: names,
                confirm: { recorder.record("confirmed") }, writeName: { recorder.record("writeName:\($0)") })
        }
        #expect(recorder.events.isEmpty)
        #expect(names.value == nil)
    }
}
