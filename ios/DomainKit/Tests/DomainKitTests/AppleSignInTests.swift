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

/// Apple's identity token for subject "apple-sub-a" (the claims are all `AppleSignIn` reads).
private let tokenA = "h." + Data(#"{"sub":"apple-sub-a"}"#.utf8).base64EncodedString()
    .replacingOccurrences(of: "=", with: "") + ".s"

/// The local session (Amplify's Keychain user) the fake reads after the exchange.
private func local(_ recorder: Recorder, id: String = "user-a", username: String = "user-a")
    -> @Sendable () async -> SignedInAccount? {
    { recorder.record("currentAccount(local)"); return SignedInAccount(id: id, username: username) }
}

@Suite struct AppleSignInTests {
    /// From a guest: appleStart, then the confirmation from local reads only (no GetUser, no attribute write,
    /// no sign-out), with the account's address derived from Apple's subject; then the name write.
    @Test func aGuestSignInConfirmsAfterOneCallAndWritesTheNameAfter() async throws {
        let recorder = Recorder()
        let backend = FakeBackend(recorder: recorder)
        let names = PendingAppleName(store: Memory())
        let confirmed = Confirmed()
        let nameSave = try await AppleSignIn.run(
            tokenA, on: backend, appleSubject: "apple-sub-a", name: "Anna Smith", names: names,
            currentAccount: local(recorder),
            confirm: { await confirmed.set($0); recorder.record("confirmed") },
            writeName: { recorder.record("writeName:\($0)") })
        #expect(Array(recorder.events.prefix(3)) == ["apple", "currentAccount(local)", "confirmed"])
        #expect(await confirmed.user == AuthUser(
            id: "user-a", email: AppleAccountEmail.reservedAddress(appleSubject: "apple-sub-a")))
        await nameSave.value
        #expect(recorder.events == ["apple", "currentAccount(local)", "confirmed", "currentAccount(local)",
                                    "writeName:Anna Smith"])
        #expect(names.value == nil)
    }

    /// TKL-1252 guarantee: a live session is still signed out first.
    @Test func aLiveSessionIsSignedOutBeforeAppleStart() async throws {
        let recorder = Recorder()
        let backend = FakeBackend(recorder: recorder, signedIn: true)
        let names = PendingAppleName(store: Memory())
        let nameSave = try await AppleSignIn.run(
            tokenA, on: backend, appleSubject: "apple-sub-a", name: nil, names: names,
            currentAccount: local(recorder),
            confirm: { _ in recorder.record("confirmed") }, writeName: { recorder.record("writeName:\($0)") })
        await nameSave.value
        #expect(recorder.events == ["signOut", "apple", "currentAccount(local)", "confirmed"])
    }

    /// A slow name write never holds the confirmation.
    @Test func aSlowNameWriteDoesNotHoldTheConfirmation() async throws {
        let recorder = Recorder()
        let names = PendingAppleName(store: Memory())
        let nameSave = try await AppleSignIn.run(
            tokenA, on: FakeBackend(recorder: recorder), appleSubject: "apple-sub-a", name: "Anna", names: names,
            currentAccount: local(recorder),
            confirm: { _ in recorder.record("confirmed") },
            writeName: { _ in
                try await Task.sleep(for: .seconds(30))
                recorder.record("writeName")
            })
        #expect(Array(recorder.events.prefix(3)) == ["apple", "currentAccount(local)", "confirmed"])
        #expect(!recorder.events.contains("writeName"))
        nameSave.cancel()
    }

    /// The write fails: the name stays kept for this account, so the next launch's `restore` saves it.
    @Test func aFailedNameWriteKeepsTheName() async throws {
        let recorder = Recorder()
        let store = Memory()
        let names = PendingAppleName(store: store)
        let nameSave = try await AppleSignIn.run(
            tokenA, on: FakeBackend(recorder: recorder), appleSubject: "apple-sub-a", name: "Anna Smith",
            names: names, currentAccount: local(recorder),
            confirm: { _ in recorder.record("confirmed") }, writeName: { _ in throw WriteFailed() })
        await nameSave.value
        #expect(!recorder.events.contains { $0.hasPrefix("writeName") })
        // A relaunch reads the same store, signed in to the same account.
        #expect(PendingAppleName(store: store).value == "Anna Smith")
        #expect(PendingAppleName(store: store).account == "user-a")
        await PendingAppleName(store: store).save(currentAccount: { "user-a" }) { recorder.record("writeName:\($0)") }
        #expect(PendingAppleName(store: store).value == nil)
        #expect(recorder.events.last == "writeName:Anna Smith")
    }

    /// The account switches before the deferred write runs: the write is skipped and the name stays for its owner.
    @Test func theDeferredWriteGoesOnlyToTheAccountThatSuppliedTheName() async throws {
        let recorder = Recorder()
        let store = Memory()
        let switched = Switch()
        let nameSave = try await AppleSignIn.run(
            tokenA, on: FakeBackend(recorder: recorder), appleSubject: "apple-sub-a", name: "Anna Smith",
            names: PendingAppleName(store: store),
            currentAccount: {
                await switched.isOn ? SignedInAccount(id: "user-b", username: "user-b")
                    : SignedInAccount(id: "user-a", username: "user-a")
            },
            confirm: { _ in await switched.turnOn() }, writeName: { recorder.record("writeName:\($0)") })
        await nameSave.value
        #expect(!recorder.events.contains { $0.hasPrefix("writeName") })
        #expect(PendingAppleName(store: store).value == "Anna Smith")
        #expect(PendingAppleName(store: store).account == "user-a")
    }

    /// No local session after the exchange: confirm gets nil (the UI shows the failure), no name is kept.
    @Test func noLocalSessionConfirmsNilAndKeepsNoName() async throws {
        let recorder = Recorder()
        let names = PendingAppleName(store: Memory())
        let confirmed = Confirmed()
        await confirmed.set(AuthUser(id: "placeholder", email: nil))
        let nameSave = try await AppleSignIn.run(
            tokenA, on: FakeBackend(recorder: recorder), appleSubject: "apple-sub-a", name: "Anna", names: names,
            currentAccount: { nil },
            confirm: { await confirmed.set($0) }, writeName: { recorder.record("writeName:\($0)") })
        await nameSave.value
        #expect(await confirmed.user == nil)
        #expect(names.value == nil)
        #expect(!recorder.events.contains { $0.hasPrefix("writeName") })
    }

    /// Without Apple's subject, the pool username stands in when it is an address.
    @Test func withoutASubjectTheUsernameAddressStandsIn() async throws {
        let recorder = Recorder()
        let confirmed = Confirmed()
        _ = try await AppleSignIn.run(
            "", on: FakeBackend(recorder: recorder), appleSubject: nil, name: nil,
            names: PendingAppleName(store: Memory()),
            currentAccount: local(recorder, username: "abc@apple-signin.invalid"),
            confirm: { await confirmed.set($0) }, writeName: { _ in })
        #expect(await confirmed.user == AuthUser(id: "user-a", email: "abc@apple-signin.invalid"))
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
                tokenA, on: Failing(), appleSubject: "apple-sub-a", name: "Anna", names: names,
                currentAccount: local(recorder),
                confirm: { _ in recorder.record("confirmed") }, writeName: { recorder.record("writeName:\($0)") })
        }
        #expect(recorder.events.isEmpty)
        #expect(names.value == nil)
    }
}

private actor Confirmed {
    var user: AuthUser?
    func set(_ user: AuthUser?) { self.user = user }
}

private actor Switch {
    var isOn = false
    func turnOn() { isOn = true }
}
