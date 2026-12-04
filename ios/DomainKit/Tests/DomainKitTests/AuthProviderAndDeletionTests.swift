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
