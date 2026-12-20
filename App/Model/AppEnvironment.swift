import Foundation
import PhaineinCore

/// Wires the app's long-lived services together. One per scene (the app has one scene).
@MainActor
final class AppEnvironment {
    let config: ConfigStore
    let blocker: ContentBlocker
    let userContent: UserContentLoader
    let factory: WebViewFactory
    let tabs: TabManager

    init() {
        AppFiles.bootstrap()
        config = ConfigStore(fileURL: AppFiles.config)
        blocker = ContentBlocker(metadataURL: AppFiles.blockerMetadata)
        userContent = UserContentLoader(scriptsDir: AppFiles.scripts, stylesDir: AppFiles.styles)
        factory = WebViewFactory(config: config, blocker: blocker, userContent: userContent)
        tabs = TabManager(factory: factory, store: SessionStore(fileURL: AppFiles.session))
    }

    /// Fast path first: look up rule lists WebKit already compiled (milliseconds), so the
    /// first page loads with blocking on. Downloading and recompiling happens afterwards.
    func start() async {
        _ = userContent.reloadIfChanged()
        await blocker.loadCompiled()
        Task { await refreshFilterLists(force: false) }
    }

    func refreshFilterLists(force: Bool) async {
        await blocker.update(config.config.blocking, force: force)
        tabs.reapplyContentRules()
    }

    func reloadEditableFiles() {
        let configChanged = config.reloadIfChanged()
        let scriptsChanged = userContent.reloadIfChanged()
        if scriptsChanged { tabs.reinstallUserContent() }
        if configChanged {
            tabs.reapplyContentRules()
            Task { await refreshFilterLists(force: false) }
        }
    }
}
