// Sign in with Apple, Google (TKL-965) or an emailed code (TKL-928 skeleton; the approved
// look comes in TKL-930). Email → "Send code" → code → signed in, then the sheet says who is signed in
// ("Signed in as …", TKL-1254) and closes itself, whichever screen opened it.
// Never a blocking spinner: the button says what is happening inline while a
// call is in flight, and dismissal/account-switch controls lock until send or
// verification finishes so a late completion can't sign in behind a dismissed
// sheet.
import SwiftUI
import DomainKit

struct SignInSheet: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""
    /// TKL-1254: "Signed in as …", shown in place of the form once a sign-in finishes, before the sheet closes.
    @State private var confirmation: String?
    @FocusState private var focus: Field?

    private enum Field { case email, code }

    var body: some View {
        NavigationStack {
            if let confirmation {
                confirmed(confirmation)
            } else {
                form
            }
        }
        .tint(.ccInk)
        .interactiveDismissDisabled(!auth.phase.canDismissSignIn && confirmation == nil)
        .onChange(of: auth.phase) { old, phase in
            if let user = SignInConfirmation.user(from: old, to: phase) {
                let line = SignInConfirmation.message(for: user)
                withAnimation { confirmation = line }
                AccessibilityNotification.Announcement(line).post()
                Task {
                    try? await Task.sleep(for: Self.confirmationHold)
                    dismiss()
                }
                return
            }
            switch phase {
            case .signedIn: if confirmation == nil { dismiss() }
            case .awaitingCode: if focus == .email || focus == nil { focus = .code }
            default: break
            }
        }
    }

    /// Long enough to read the line; the person can close it sooner with Done.
    static let confirmationHold: Duration = .seconds(1.6)

    private func confirmed(_ line: String) -> some View {
        VStack(spacing: ChapelSpace.m) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(.ccChapel)
                .accessibilityHidden(true)
            Text(line)
                .font(.ccUI(17))
                .foregroundStyle(.ccInk)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("signIn.confirmation")
        }
        .padding(ChapelSpace.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
        .navigationTitle("Signed in")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("signIn.done")
            }
        }
    }

    private var form: some View {
        Form {
            if codeEmail == nil {
                Section {
                    ProviderSignInButtons()
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }
            }
            Section {
                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .focused($focus, equals: .email)
                    .onSubmit(send)
                    .disabled(auth.phase.isInFlight || codeEmail != nil)
                    .accessibilityIdentifier("signIn.email")
                if codeEmail == nil {
                    Button(isSending ? "Sending…" : "Send code", action: send)
                        .disabled(auth.phase.isInFlight)
                        .foregroundStyle(.ccChapel)
                        .accessibilityIdentifier("signIn.send")
                }
            } footer: {
                if codeEmail == nil {
                    Text("We'll email you a code. No password.")
                }
            }

            if let codeEmail {
                Section {
                    TextField(codePlaceholder, text: $code)
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        .focused($focus, equals: .code)
                        .onSubmit(verify)
                        .disabled(isVerifying)
                        .accessibilityIdentifier("signIn.code")
                    Button(isVerifying ? "Checking…" : "Sign in", action: verify)
                        .disabled(isVerifying)
                        .foregroundStyle(.ccChapel)
                        .accessibilityIdentifier("signIn.verify")
                    Button("Use a different email") {
                        guard auth.cancelCode() else { return }
                        code = ""
                        focus = .email
                    }
                    .disabled(!auth.phase.canCancelCode)
                    .foregroundStyle(.ccInk2)
                    .accessibilityIdentifier("signIn.differentEmail")
                } footer: {
                    Text("Sent to \(codeEmail).")
                }
            }

            if let message = errorMessage {
                Section {
                    Text(message)
                        .foregroundStyle(.ccDanger)
                        .accessibilityIdentifier("signIn.error")
                }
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
                .accessibilityIdentifier("signIn.cancel")
            }
        }
        .onAppear {
            focus = codeEmail == nil ? .email : .code
        }
        #if DEBUG
        .task { await runTestDriver() }
        #endif
    }

    /// The address a code was sent to, once one is on its way or being checked.
    private var codeEmail: String? {
        switch auth.phase {
        case .awaitingCode(let email, _), .verifying(let email, _, _), .signingIn(let email): email
        default: nil
        }
    }

    private var codePlaceholder: String {
        // StudioAuth doesn't say whether it sent a 6-digit sign-up or an 8-digit sign-in code (TKL-965).
        "Code from the email"
    }

    private var isSending: Bool {
        if case .sendingCode = auth.phase { return true }
        return false
    }

    private var isVerifying: Bool {
        switch auth.phase {
        case .verifying, .signingIn: true
        default: false
        }
    }

    private var errorMessage: String? {
        switch auth.lastError {
        case .invalidEmail: "Enter an email address like name@example.com."
        case .invalidCode: "Enter the 6- or 8-digit code from the email."
        case .sendFailed(let message): "Couldn't send the code. \(message)"
        case .verifyFailed(let message): message
        case .providerFailed(let message): message
        case nil: nil
        }
    }

    #if DEBUG
    /// Test aid for the headless simulator (no taps), driving this sheet's own
    /// buttons: `-SignInEmail <address>` prefills the email, `-SignInAutoSend YES`
    /// sends the code, and `-SignInCodeFile <host path>` types each new code
    /// written to that file and submits it two seconds later (time for a
    /// screenshot of code entry). Only ever the dev pool's test inbox.
    private func runTestDriver() async {
        let defaults = UserDefaults.standard
        // TKL-1254: `-SignInStubVerifyDelay 1 -SignInStubApple <address|none>` finishes a stubbed Apple sign-in from
        // this sheet, wherever it was opened, to show its confirmation.
        if let stub = defaults.string(forKey: "SignInStubApple"), auth.phase == .guest {
            try? await Task.sleep(for: .seconds(1))
            await auth.stubAppleSignIn(email: stub == "none" ? nil : stub)
            return
        }
        if email.isEmpty, let prefill = defaults.string(forKey: "SignInEmail") { email = prefill }
        if defaults.bool(forKey: "SignInAutoSend"), codeEmail == nil { send() }
        guard let path = defaults.string(forKey: "SignInCodeFile") else { return }
        var submitted: String?
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard case .awaitingCode = auth.phase,
                  let raw = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let next = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !next.isEmpty, next != submitted else { continue }
            submitted = next
            code = next
            try? await Task.sleep(for: .seconds(2))
            verify()
        }
    }
    #endif

    private func send() {
        Task { await auth.sendCode(email: email) }
    }

    private func verify() {
        guard let codeEmail else { return }
        Task { await auth.verify(email: codeEmail, code: code) }
    }
}
