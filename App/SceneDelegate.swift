import UIKit

/// One scene. On iPhone Duo, folding and unfolding keeps this scene alive and only
/// changes its size and traits (Apple: "size-class and trait changes, not a scene
/// disconnect"), so the tab, scroll position and a half-typed address all survive
/// without help. The session file is for when the app is killed.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var app: AppEnvironment?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let env = AppEnvironment()
        app = env
        let window = UIWindow(windowScene: windowScene)
        let browser = BrowserViewController(env: env)
        window.rootViewController = browser
        window.makeKeyAndVisible()
        self.window = window

        var openURL = connectionOptions.urlContexts.first?.url
        #if DEBUG
        if openURL == nil { openURL = ScreenshotScript.urls.first }
        #endif
        Task { @MainActor in
            await env.start()
            browser.start(opening: openURL)
            #if DEBUG
            browser.runScreenshotScript()
            #endif
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url,
              let browser = window?.rootViewController as? BrowserViewController else { return }
        browser.open(url, inNewTab: true)
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Pick up edits made in the Files app while we were away: no rebuild, no restart.
        app?.reloadEditableFiles()
        (window?.rootViewController as? BrowserViewController)?.configDidChange()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        app?.tabs.saveNow()
    }
}
