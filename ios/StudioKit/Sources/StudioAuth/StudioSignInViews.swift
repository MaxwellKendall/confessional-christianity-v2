#if canImport(SwiftUI) && canImport(AuthenticationServices)
import AuthenticationServices
import SwiftUI

/// TKL-963: how the sign-in buttons and sheet look. Set it with `.studioSignInStyle(_:)`; each app restyles here.
public struct StudioSignInStyle {
    public var showsApple: Bool
    public var showsGoogle: Bool
    public var appleButton: SignInWithAppleButton.Style
    public var googleBackground: Color
    public var googleForeground: Color
    public var buttonHeight: CGFloat
    public var cornerRadius: CGFloat
    public var spacing: CGFloat
    public var font: Font
    public var accent: Color

    public init(
        showsApple: Bool = true,
        showsGoogle: Bool = true,
        appleButton: SignInWithAppleButton.Style = .black,
        googleBackground: Color = .white,
        googleForeground: Color = .black,
        buttonHeight: CGFloat = 50,
        cornerRadius: CGFloat = 10,
        spacing: CGFloat = 12,
        font: Font = .body.weight(.semibold),
        accent: Color = .accentColor
    ) {
        self.showsApple = showsApple
        self.showsGoogle = showsGoogle
        self.appleButton = appleButton
        self.googleBackground = googleBackground
        self.googleForeground = googleForeground
        self.buttonHeight = buttonHeight
        self.cornerRadius = cornerRadius
        self.spacing = spacing
        self.font = font
        self.accent = accent
    }

    public static let standard = StudioSignInStyle()
}

private struct StudioSignInStyleKey: EnvironmentKey {
    static let defaultValue = StudioSignInStyle.standard
}

public extension EnvironmentValues {
    var studioSignInStyle: StudioSignInStyle {
        get { self[StudioSignInStyleKey.self] }
        set { self[StudioSignInStyleKey.self] = newValue }
    }
}

public extension View {
    func studioSignInStyle(_ style: StudioSignInStyle) -> some View { environment(\.studioSignInStyle, style) }
}

/// Sign in with Apple and Continue with Google. Errors (not cancels) go to `onError`.
public struct StudioSignInButtons: View {
    @ObservedObject private var auth: StudioAuth
    private let onError: @MainActor (String) -> Void
    @Environment(\.studioSignInStyle) private var style
    @State private var nonce = ""
    @State private var busy = false

    public init(auth: StudioAuth, onError: @escaping @MainActor (String) -> Void = { _ in }) {
        self.auth = auth
        self.onError = onError
    }

    public var body: some View {
        VStack(spacing: style.spacing) {
            if style.showsApple {
                SignInWithAppleButton(.signIn) { request in
                    nonce = AppleNonce.random()
                    request.requestedScopes = [.email]
                    request.nonce = AppleNonce.sha256(nonce)
                } onCompletion: { result in
                    apple(result)
                }
                .signInWithAppleButtonStyle(style.appleButton)
                .frame(height: style.buttonHeight)
                .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius))
                .accessibilityIdentifier("studio.apple")
            }
            if style.showsGoogle {
                Button {
                    run { try await auth.signInWithGoogle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("G").font(.title3.weight(.bold))
                        Text("Continue with Google")
                    }
                    .font(style.font)
                    .frame(maxWidth: .infinity, minHeight: style.buttonHeight)
                    .foregroundStyle(style.googleForeground)
                    .background(style.googleBackground)
                    .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: style.cornerRadius).stroke(Color.secondary.opacity(0.4)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio.google")
            }
        }
        .disabled(busy)
    }

    private func apple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            onError(error.localizedDescription)
        case .success(let authorization):
            guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = apple.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                onError("Apple didn't return an identity token. Try again.")
                return
            }
            let credential = AppleCredential(
                identityToken: token,
                nonce: nonce,
                authorizationCode: apple.authorizationCode.flatMap { String(data: $0, encoding: .utf8) })
            run { try await auth.signInWithApple(credential) }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch {
                if Self.isCancel(error) { return }
                onError(error.localizedDescription)
            }
        }
    }

    private static func isCancel(_ error: Error) -> Bool {
        if (error as? ASAuthorizationError)?.code == .canceled { return true }
        if let web = error as? ASWebAuthenticationSessionError, web.code == .canceledLogin { return true }
        return String(describing: error).localizedCaseInsensitiveContains("cancel")
    }
}

/// The whole signed-out screen: Apple, Google, then an emailed code. Put it in a sheet or a full screen.
public struct StudioSignInSheet: View {
    @ObservedObject private var auth: StudioAuth
    private let title: String
    @Environment(\.studioSignInStyle) private var style
    @State private var email = ""
    @State private var code = ""
    @State private var message: String?
    @State private var error: String?
    @State private var busy = false

    public init(auth: StudioAuth, title: String = "Sign in") {
        self.auth = auth
        self.title = title
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: style.spacing) {
            Text(title).font(.largeTitle.weight(.bold))
            switch auth.state {
            case .awaitingCode(let address):
                codeForm(address)
            default:
                StudioSignInButtons(auth: auth) { error = $0 }
                HStack {
                    Rectangle().frame(height: 1).foregroundStyle(.secondary.opacity(0.3))
                    Text("or").foregroundStyle(.secondary)
                    Rectangle().frame(height: 1).foregroundStyle(.secondary.opacity(0.3))
                }
                emailForm
            }
            if let message { Text(message).foregroundStyle(.secondary) }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .padding()
        .disabled(busy)
    }

    private var emailForm: some View {
        VStack(spacing: style.spacing) {
            TextField("Email", text: $email)
                .autocorrectionDisabled()
                #if os(iOS)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif
                .textFieldStyle(.roundedBorder)
            Button("Send code") {
                run {
                    try await auth.sendCode(to: email)
                    email = ""
                    code = ""
                }
            }
            .primary(style)
            .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func codeForm(_ address: String) -> some View {
        VStack(alignment: .leading, spacing: style.spacing) {
            Text("Enter the code sent to \(address).")
            TextField("Code", text: $code)
                #if os(iOS)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                #endif
                .textFieldStyle(.roundedBorder)
            Button("Confirm code") {
                run {
                    let outcome = try await auth.confirm(code: code)
                    code = ""
                    if outcome == .awaitingSignInCode { message = "Account confirmed. Enter the new sign-in code." }
                }
            }
            .primary(style)
            .disabled(SignInCode.normalize(code) == nil)
            // A temporary error can end the backend challenge; ask for a new code without relaunching.
            Button("Send a new code") {
                run {
                    try await auth.resendCode()
                    code = ""
                    message = "A new code is on its way."
                }
            }
            Button("Use a different email") { run { await auth.cancel(); code = "" } }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = nil
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
}

private extension View {
    func primary(_ style: StudioSignInStyle) -> some View {
        font(style.font)
            .frame(maxWidth: .infinity, minHeight: style.buttonHeight)
            .background(style.accent)
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius))
            .buttonStyle(.plain)
    }
}
#endif
