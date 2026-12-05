import Foundation

/// TKL-1258: whether signing out opens Cognito's hosted logout page in a browser sheet, which iOS words as
/// "…wants to use … to sign in". amplify-swift opens it only for a hosted-UI sign-in that shared Safari's cookies.
/// Google signs in privately since TKL-1258, so only a Google session signed in before that build still opens it,
/// once. Email-code and Apple sessions never do. The plugin has no public way to skip the page, so the sign-out
/// confirmation says it will open and why.
public enum GoogleSignOutPage {
    /// `idToken`: the session's Cognito ID token (its `identities` claim names the federated provider).
    /// `privateSignInUserId`: the account this iPhone last signed in to with a private Google sign-in.
    public static func opens(idToken: String?, userId: String, privateSignInUserId: String?) -> Bool {
        guard let idToken, isGoogle(idToken: idToken) else { return false }
        return privateSignInUserId != userId
    }

    static func isGoogle(idToken: String) -> Bool {
        guard let identities = AppleIdentityToken.claims(idToken)?["identities"] as? [[String: Any]] else { return false }
        return identities.contains { ($0["providerName"] as? String) == "Google" }
    }
}

public enum SignOutCopy {
    /// Under the sign-out confirmation, for a Google session that will open the logout page.
    public static let googlePageNotice = """
        You signed in with Google before this update, so a Google page opens for a moment to finish signing out. \
        iPhone asks to "sign in" there; it only signs you out. It won't open again after this.
        """
    /// Settings, when the sign-out didn't happen (the page was cancelled, or Amplify refused).
    public static let failed = "Couldn't sign out, so you're still signed in. Try again."
}
