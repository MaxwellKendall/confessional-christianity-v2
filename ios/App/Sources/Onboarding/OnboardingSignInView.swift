import SwiftUI
import DomainKit

struct OnboardingSignInView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                if auth.isConfigured {
                    if auth.phase.pendingEmail == nil {
                        Section {
                            ProviderSignInButtons()
                                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                        }
                    }
                    Section {
                        if case .awaitingCode = auth.phase {
                            codeFields
                        } else if isConfirming {
                            codeFields.disabled(true)
                        } else {
                            TextField("Email", text: $email)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .disabled(auth.phase.isInFlight)
                            Button(isSending ? "Sending…" : "Send code") {
                                Task { await auth.sendCode(email: email) }
                            }
                            .disabled(auth.phase.isInFlight || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    if let error = auth.lastError {
                        Text(message(for: error)).foregroundStyle(.ccDanger)
                    }
                } else {
                    Text("Sign-in is unavailable on this device.")
                }
            }
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        guard auth.phase.canDismissSignIn else { return }
                        auth.cancelCode()
                        dismiss()
                    }
                    .disabled(!auth.phase.canDismissSignIn)
                }
            }
        }
        .tint(.ccChapel)
        .interactiveDismissDisabled(!auth.phase.canDismissSignIn)
    }

    private var codeFields: some View {
        Group {
            Text("Enter the code sent to \(auth.phase.pendingEmail ?? email).")
            TextField(codePlaceholder, text: $code)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
            Button("Verify code") { Task { await auth.verifyCode(code) } }
                .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Use a different email") {
                guard auth.cancelCode() else { return }
                code = ""
            }
            .disabled(!auth.phase.canCancelCode)
        }
    }

    private var codePlaceholder: String {
        // StudioAuth doesn't say whether it sent a 6-digit sign-up or an 8-digit sign-in code (TKL-965).
        "Code from the email"
    }

    private var isConfirming: Bool {
        switch auth.phase {
        case .verifying, .signingIn: true
        default: false
        }
    }

    private var isSending: Bool {
        if case .sendingCode = auth.phase { return true }
        return false
    }

    private func message(for error: DomainKit.AuthError) -> String {
        switch error {
        case .invalidEmail: "Enter a valid email address."
        case .invalidCode: "Enter the 6- or 8-digit code from your email."
        case .sendFailed: "The code couldn’t be sent. Please try again."
        case .verifyFailed: "The code couldn’t be verified. Check the code and try again."
        case .providerFailed(let message): message
        }
    }
}
