// TKL-965: Sign in with Apple (above the email path, App Review 4.8) and Google on the
// studio pool. Placeholder look; TKL-930 brings the approved design. Never a blocking
// spinner: while one is in flight its label says so and the other controls lock.
import AuthenticationServices
import SwiftUI
import DomainKit

struct ProviderSignInButtons: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 10) {
            SignInWithAppleButton(.signIn) { request in
                auth.prepareAppleRequest(request)
            } onCompletion: { result in
                Task { await auth.completeApple(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 48)
            .disabled(auth.phase.isInFlight)
            .accessibilityIdentifier("signIn.apple")

            Button {
                Task { await auth.signInWithGoogle() }
            } label: {
                Text(auth.phase == .signingInWithProvider(.google) ? "Opening Google…" : "Continue with Google")
                    .font(.system(size: 17, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.ccInk3, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.ccInk)
            .disabled(auth.phase.isInFlight)
            .accessibilityIdentifier("signIn.google")

            if auth.phase == .signingInWithProvider(.apple) {
                Text("Signing in with Apple…")
                    .font(.footnote)
                    .foregroundStyle(.ccInk2)
                    .accessibilityIdentifier("signIn.providerProgress")
            }
        }
    }
}
