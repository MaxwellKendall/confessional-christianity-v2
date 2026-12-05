import Foundation
import Testing
@testable import DomainKit

// TKL-965: Sign in with Apple, Google (hosted) and in-app account deletion on the studio pool.
@Suite struct AuthProviderTests {
    private let user = AuthUser(id: "sub-1", email: "parent@example.com")

    @Test(arguments: [SignInProvider.apple, .google])
    func providerSignInFromGuestIsInFlightThenSignedIn(provider: SignInProvider) {
        var machine = AuthMachine(phase: .guest)
        do { let accepted = machine.handle(.startProvider(provider)); #expect(accepted) }
        #expect(machine.phase == .signingInWithProvider(provider))
        #expect(machine.phase.isInFlight)
        #expect(!machine.phase.canDismissSignIn)
        #expect(machine.phase.pendingEmail == nil)
        do { let accepted = machine.handle(.verified(user)); #expect(accepted) }
        #expect(machine.phase == .signedIn(user))
        #expect(machine.lastError == nil)
    }

    @Test func appleFromTheCodeFormDropsThePendingCode() {
        var machine = AuthMachine(phase: .awaitingCode(email: "parent@example.com", purpose: .signIn))
        do { let accepted = machine.handle(.startProvider(.apple)); #expect(accepted) }
        #expect(machine.phase == .signingInWithProvider(.apple))
    }

    @Test func cancellingTheAppleSheetReturnsToGuestWithNoError() {
        var machine = AuthMachine(phase: .guest)
        machine.handle(.startProvider(.apple))
        do { let accepted = machine.handle(.providerCancelled); #expect(accepted) }
        #expect(machine.phase == .guest)
        #expect(machine.lastError == nil)
    }

    @Test func aProviderFailureReturnsToGuestWithItsMessage() {
        var machine = AuthMachine(phase: .guest)
        machine.handle(.startProvider(.google))
        do { let accepted = machine.handle(.providerFailed("Google sign-in failed. Try again.")); #expect(accepted) }
        #expect(machine.phase == .guest)
        #expect(machine.lastError == .providerFailed("Google sign-in failed. Try again."))
    }

    @Test func providersCantStartWhileACodeIsBeingVerifiedOrWhenSignedIn() {
        var verifying = AuthMachine(phase: .verifying(email: "parent@example.com", code: "12345678"))
        do { let accepted = verifying.handle(.startProvider(.apple)); #expect(!accepted) }
        var signedIn = AuthMachine(phase: .signedIn(user))
        do { let accepted = signedIn.handle(.startProvider(.google)); #expect(!accepted) }
    }

    @Test func aDeletedAccountLeavesTheAppAGuest() {
        var machine = AuthMachine(phase: .signedIn(user))
        do { let accepted = machine.handle(.accountDeleted); #expect(accepted) }
        #expect(machine.phase == .guest)
    }

    @Test(arguments: [
        ("parent@example.com", "parent@example.com"),
        ("3f9a@apple-signin.invalid", "Apple ID"),
        (nil, "Signed in"),
    ] as [(String?, String)])
    func accountLabelHidesApplesPlaceholderAddress(email: String?, label: String) {
        #expect(AuthUser(id: "sub-1", email: email).accountLabel == label)
    }
}

@Suite struct AccountDeletionTests {
    @Test func confirmThenDeleteThenDone() {
        var machine = AccountDeletionMachine()
        #expect(machine.phase == .idle)
        do { let accepted = machine.handle(.request); #expect(accepted) }
        #expect(machine.phase == .confirming)
        do { let accepted = machine.handle(.confirm); #expect(accepted) }
        #expect(machine.phase == .deleting)
        #expect(machine.phase.isInFlight)
        do { let accepted = machine.handle(.succeeded); #expect(accepted) }
        #expect(machine.phase == .done)
    }

    @Test func cancelFromTheConfirmationDeletesNothing() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        do { let accepted = machine.handle(.cancel); #expect(accepted) }
        #expect(machine.phase == .idle)
    }

    @Test func aFailureShowsInlineAndRetryDeletesAgain() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        machine.handle(.confirm)
        do { let accepted = machine.handle(.failed(.message("Apple couldn't revoke the sign-in. Nothing was deleted."))); #expect(accepted) }
        #expect(machine.phase == .failed(.message("Apple couldn't revoke the sign-in. Nothing was deleted.")))
        #expect(!machine.phase.isInFlight)
        do { let accepted = machine.handle(.retry); #expect(accepted) }
        #expect(machine.phase == .deleting)
    }

    @Test func unauthorizedAsksToSignInAgain() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        machine.handle(.confirm)
        machine.handle(.failed(.signInAgain))
        #expect(machine.phase == .failed(.signInAgain))
        #expect(machine.phase.failureMessage == "Sign in again, then delete your account.")
        do { let accepted = machine.handle(.cancel); #expect(accepted) }
        #expect(machine.phase == .idle)
    }

    @Test func cantConfirmTwiceOrSucceedWithoutDeleting() {
        var machine = AccountDeletionMachine()
        do { let accepted = machine.handle(.confirm); #expect(!accepted) }
        do { let accepted = machine.handle(.succeeded); #expect(!accepted) }
        machine.handle(.request)
        machine.handle(.confirm)
        do { let accepted = machine.handle(.confirm); #expect(!accepted) }
        do { let accepted = machine.handle(.cancel); #expect(!accepted) }
    }

    @Test func theConfirmationSaysWhatIsRemoved() {
        let body = AccountDeletionCopy.confirmation
        #expect(body.contains("this iPhone"))
        #expect(body.contains("shared with another parent"))
        #expect(AccountDeletionCopy.button == "Delete Account")
    }
}

// TKL-965 [verify] finding 1: an Apple user's deletion runs a fresh Sign in with Apple first, so the studio endpoint
// can revoke Apple's tokens before anything is deleted. Each attempt (and each Retry) asks Apple for a fresh code.
@Suite struct AppleDeletionTests {
    @Test func appleUsersAreTheReservedAppleAddresses() {
        #expect(AccountDeletionPlan.needsApple(email: "3f9a0c@apple-signin.invalid"))
        #expect(!AccountDeletionPlan.needsApple(email: "parent@example.com"))
        #expect(!AccountDeletionPlan.needsApple(email: nil))
    }

    @Test func confirmingAnAppleUserAsksAppleThenDeletes() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        do { let accepted = machine.handle(.confirmWithApple); #expect(accepted) }
        #expect(machine.phase == .confirmingWithApple)
        #expect(machine.phase.isInFlight)
        do { let accepted = machine.handle(.appleConfirmed); #expect(accepted) }
        #expect(machine.phase == .deleting)
        do { let accepted = machine.handle(.succeeded); #expect(accepted) }
        #expect(machine.phase == .done)
    }

    @Test func cancellingApplesSheetDeletesNothingAndOffersRetry() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        machine.handle(.confirmWithApple)
        do { let accepted = machine.handle(.failed(.appleNotConfirmed)); #expect(accepted) }
        #expect(machine.phase == .failed(.appleNotConfirmed))
        #expect(machine.phase.failureMessage?.contains("Nothing was deleted") == true)
        // Retry asks Apple again for a fresh code.
        do { let accepted = machine.handle(.retryWithApple); #expect(accepted) }
        #expect(machine.phase == .confirmingWithApple)
    }

    @Test func theEndpointAskingForAppleRunsAppleFromDeleting() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        machine.handle(.confirm)
        do { let accepted = machine.handle(.appleRequired); #expect(accepted) }
        #expect(machine.phase == .confirmingWithApple)
    }

    @Test func appleCantBeConfirmedWithoutBeingAsked() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        do { let accepted = machine.handle(.appleConfirmed); #expect(!accepted) }
        #expect(machine.phase == .confirming)
    }

    @Test func aRevocationFailureShowsTheServerMessageWithRetry() {
        var machine = AccountDeletionMachine()
        machine.handle(.request)
        machine.handle(.confirmWithApple)
        machine.handle(.appleConfirmed)
        machine.handle(.failed(.message("Apple didn't confirm. Nothing was deleted. Try again.")))
        #expect(machine.phase.failureMessage == "Apple didn't confirm. Nothing was deleted. Try again.")
        do { let accepted = machine.handle(.retryWithApple); #expect(accepted) }
    }
}

// TKL-965 [verify] finding 2: Apple sends the name only on the first authorization, so it is kept on this iPhone until
// the account's `name` attribute is saved, and retried on the next launch if saving failed.
@Suite struct PendingAppleNameTests {
    final class Memory: KeyValueStore, @unchecked Sendable {
        var values: [String: String] = [:]
        func string(forKey key: String) -> String? { values[key] }
        func set(_ value: String?, forKey key: String) { values[key] = value }
    }

    @Test func formatsApplesNameAndIgnoresAnEmptyOne() {
        var name = PersonNameComponents()
        name.givenName = "Anna"
        name.familyName = "Bunyan"
        #expect(PendingAppleName.formatted(name) == "Anna Bunyan")
        #expect(PendingAppleName.formatted(PersonNameComponents()) == nil)
        #expect(PendingAppleName.formatted(nil) == nil)
    }

    @Test func keptUntilSavedThenCleared() {
        let store = Memory()
        let pending = PendingAppleName(store: store)
        pending.keep("Anna Bunyan", account: "user-a")
        #expect(pending.value == "Anna Bunyan")
        #expect(pending.account == "user-a")
        pending.saved()
        #expect(pending.value == nil)
        #expect(pending.account == nil)
    }

    @Test func aLaterSignInWithoutANameDoesntDropTheKeptOne() {
        let store = Memory()
        let pending = PendingAppleName(store: store)
        pending.keep("Anna Bunyan", account: "user-a")
        pending.keep(nil, account: "user-a")
        #expect(PendingAppleName(store: store).value == "Anna Bunyan")
    }

    /// TKL-1257 [verify] finding 2: a name is kept for the account that supplied it.
    @Test func aNameWithoutAnAccountIsNotKept() {
        let pending = PendingAppleName(store: Memory())
        pending.keep("Anna Bunyan", account: nil)
        pending.keep("Anna Bunyan", account: "")
        #expect(pending.value == nil)
    }

    /// A's write failed (or the app quit before it); B signs in on the same phone and relaunches. Restore never
    /// writes A's name to B's profile, and keeps it for A.
    @Test func anotherAccountNeverReceivesTheName() async {
        let store = Memory()
        let pending = PendingAppleName(store: store)
        pending.keep("Anna Bunyan", account: "user-a")
        let writes = Writes()
        let wrote = await PendingAppleName(store: store).save(currentAccount: { "user-b" }) { await writes.add($0) }
        #expect(!wrote)
        #expect(await writes.all.isEmpty)
        #expect(PendingAppleName(store: store).value == "Anna Bunyan")
        // A signs back in: the name is written to A and cleared.
        #expect(await PendingAppleName(store: store).save(currentAccount: { "user-a" }) { await writes.add($0) })
        #expect(await writes.all == ["Anna Bunyan"])
        #expect(PendingAppleName(store: store).value == nil)
    }

    /// Signed out (no account): nothing is written, the name stays.
    @Test func signedOutWritesNothing() async {
        let store = Memory()
        PendingAppleName(store: store).keep("Anna Bunyan", account: "user-a")
        let writes = Writes()
        #expect(!(await PendingAppleName(store: store).save(currentAccount: { nil }) { await writes.add($0) }))
        #expect(await writes.all.isEmpty)
        #expect(PendingAppleName(store: store).value == "Anna Bunyan")
    }

    /// A name kept by an earlier build has no account; its owner is unknown, so it is dropped, never written.
    @Test func anUnboundNameFromAnEarlierBuildIsDropped() async {
        let store = Memory()
        store.set("Anna Bunyan", forKey: PendingAppleName.key)
        let writes = Writes()
        #expect(await PendingAppleName(store: store).save(currentAccount: { "user-b" }) { await writes.add($0) })
        #expect(await writes.all.isEmpty)
        #expect(PendingAppleName(store: store).value == nil)
    }

    actor Writes {
        var all: [String] = []
        func add(_ name: String) { all.append(name) }
    }
}
