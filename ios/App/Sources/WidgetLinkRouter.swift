// Widget taps (TKL-1158). SwiftUI delivers `onOpenURL` only to the frontmost
// presentation, so with any sheet or cover up the root never heard a widget's
// link. UIKit's scene delegate hears every URL whatever is on screen; it and the
// root's `onOpenURL` (the cold-launch path) both hand the URL here, once.
import SwiftUI
import UIKit
import DomainKit
import OSLog

let widgetLog = Logger(subsystem: "com.confessionalchristianity.app", category: "widget")

@MainActor @Observable
final class WidgetLinkRouter {
    static let shared = WidgetLinkRouter()

    /// The link waiting for RootView to follow.
    var pending: WidgetLink?
    @ObservationIgnored private var last: (url: URL, at: Date)?

    func open(_ url: URL) {
        widgetLog.log("open \(url.absoluteString, privacy: .public)")
        guard let link = WidgetLink(url: url) else { return }
        // The same tap can arrive through both paths.
        if let last, last.url == url, Date().timeIntervalSince(last.at) < 1 { return }
        last = (url, Date())
        pending = link
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = WidgetLinkSceneDelegate.self
        return configuration
    }
}

final class WidgetLinkSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        let urls = contexts.map(\.url)
        MainActor.assumeIsolated {
            for url in urls { WidgetLinkRouter.shared.open(url) }
        }
    }
}
