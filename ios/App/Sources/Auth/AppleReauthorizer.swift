// TKL-965 (App Store 5.1.1(v)): before an Apple user's account is deleted, a fresh Sign in with Apple gets an
// authorization code that the studio's deletion endpoint exchanges and revokes before deleting anything. This
// presents Apple's sheet without a button and returns that code. No name or email is asked for.
import AuthenticationServices
import DomainKit
import UIKit

@MainActor
final class AppleReauthorizer: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    enum Failure: Error { case noCode }

    private var continuation: CheckedContinuation<String, Error>?
    /// Kept alive while Apple's sheet is up.
    private var controller: ASAuthorizationController?

    func authorizationCode() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.requestedScopes = []
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let code = (authorization.credential as? ASAuthorizationAppleIDCredential)?.authorizationCode
            .map { String(decoding: $0, as: UTF8.self) }
        MainActor.assumeIsolated {
            if let code, !code.isEmpty { finish(.success(code)) } else { finish(.failure(Failure.noCode)) }
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(error)) }
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first.map(UIWindow.init(windowScene:)) ?? UIWindow()
        }
    }

    private func finish(_ result: Result<String, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        controller = nil
    }
}

/// UserDefaults behind DomainKit's KeyValueStore (the pending Apple name).
final class DefaultsKeyValueStore: KeyValueStore, @unchecked Sendable {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func string(forKey key: String) -> String? { defaults.string(forKey: key) }

    func set(_ value: String?, forKey key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
