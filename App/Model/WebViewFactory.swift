import WebKit
import PhaineinCore

/// Builds web views. Each tab gets its own WKUserContentController so blocking can be
/// switched per site without touching other tabs. Private tabs share one
/// non-persistent data store: they see each other's logins, and all of it vanishes
/// when the app quits.
@MainActor
final class WebViewFactory {
    let config: ConfigStore
    let blocker: ContentBlocker
    let userContent: UserContentLoader
    private lazy var privateStore = WKWebsiteDataStore.nonPersistent()

    init(config: ConfigStore, blocker: ContentBlocker, userContent: UserContentLoader) {
        self.config = config
        self.blocker = blocker
        self.userContent = userContent
    }

    func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = isPrivate ? privateStore : .default()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = .audio
        c.dataDetectorTypes = []
        c.upgradeKnownHostsToHTTPS = true
        c.preferences.isFraudulentWebsiteWarningEnabled = true
        c.userContentController = WKUserContentController()
        userContent.install(into: c.userContentController)
        blocker.apply(to: c.userContentController, enabled: config.config.blocking.enabled)
        return c
    }

    func makeWebView(configuration: WKWebViewConfiguration) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true  // edge swipes, WebKit's own interruptible gesture
        webView.isFindInteractionEnabled = true
        webView.allowsLinkPreview = true
        webView.isInspectable = true                          // Safari › Develop on a Mac
        webView.scrollView.keyboardDismissMode = .interactive
        webView.backgroundColor = .systemBackground
        webView.isOpaque = false
        return webView
    }
}
