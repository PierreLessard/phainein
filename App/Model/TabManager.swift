import WebKit
import PhaineinCore

@MainActor
final class Tab {
    let id: UUID
    let isPrivate: Bool
    var record: TabRecord
    /// nil until first shown, and again after the tab is discarded to save memory.
    private(set) var webView: WKWebView?
    /// Whether this tab's content controller currently has the rule lists attached.
    var blockingAttached = true

    init(record: TabRecord) {
        id = record.id
        isPrivate = record.isPrivate
        self.record = record
    }

    var title: String {
        let t = webView?.title ?? record.title
        return t.isEmpty ? (url?.phaineinDisplayHost ?? "New Tab") : t
    }

    var url: URL? { webView?.url ?? record.url }

    func attach(_ webView: WKWebView) { self.webView = webView }

    /// Folds live state into the record (what the session file stores).
    func capture() {
        guard let webView else { return }
        record.url = webView.url ?? record.url
        record.title = webView.title ?? record.title
        record.interactionState = webView.interactionState as? Data
    }

    func discardWebView() {
        capture()
        webView?.removeFromSuperview()
        webView = nil
    }
}

@MainActor
protocol TabManagerDelegate: AnyObject {
    /// A tab's web view was created; the browser installs its delegates.
    func tabManager(_ manager: TabManager, didCreateWebViewFor tab: Tab)
    func tabManager(_ manager: TabManager, didSelect tab: Tab?, previous: Tab?)
}

/// Owns the tabs. Only the selected tab and a few recent ones keep a live WKWebView;
/// the rest are restored from WebKit's interactionState when you come back to them.
@MainActor
final class TabManager {
    private(set) var tabs: [Tab] = []
    private(set) var selected: Tab?
    weak var delegate: TabManagerDelegate?

    let factory: WebViewFactory
    private let store: SessionStore
    private var saveTask: Task<Void, Never>?
    /// Live web views kept around for instant switching. Each costs a WebContent process.
    var liveLimit = 4

    init(factory: WebViewFactory, store: SessionStore) {
        self.factory = factory
        self.store = store
    }

    // MARK: Session

    func restore() -> Bool {
        guard factory.config.config.session.restore, case .restored(let snapshot) = store.load(),
              !snapshot.tabs.isEmpty else { return false }
        tabs = snapshot.tabs.map { Tab(record: $0) }
        let target = tabs.first { $0.id == snapshot.selectedTabID } ?? tabs.last!
        select(target)
        return true
    }

    func snapshot() -> SessionSnapshot {
        tabs.forEach { $0.capture() }
        return SessionSnapshot(tabs: tabs.map(\.record), selectedTabID: selected?.id)
    }

    /// Debounced: navigation can fire many events per second.
    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        try? store.save(snapshot())
    }

    // MARK: Tabs

    @discardableResult
    func newTab(url: URL?, isPrivate: Bool, configuration: WKWebViewConfiguration? = nil, select shouldSelect: Bool = true) -> Tab {
        let tab = Tab(record: TabRecord(url: url, isPrivate: isPrivate))
        if let selected, let index = tabs.firstIndex(where: { $0 === selected }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        if let configuration {
            // Popups must use the configuration WebKit hands us, or window.opener breaks.
            makeWebView(for: tab, configuration: configuration)
        }
        if shouldSelect { select(tab) }
        scheduleSave()
        return tab
    }

    func select(_ tab: Tab) {
        guard tab !== selected else { return }
        let signpost = Perf.begin("tab.switch")
        let previous = selected
        previous?.capture()
        selected = tab
        tab.record.lastActive = Date()
        if tab.webView == nil { makeWebView(for: tab, configuration: nil) }
        delegate?.tabManager(self, didSelect: tab, previous: previous)
        trimLiveWebViews()
        Perf.end(signpost)
        scheduleSave()
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        tab.discardWebView()
        if tab === selected {
            selected = nil
            let sameKind = tabs.filter { $0.isPrivate == tab.isPrivate }
            if let next = sameKind.max(by: { $0.record.lastActive < $1.record.lastActive }) ?? tabs.last {
                select(next)
            } else {
                delegate?.tabManager(self, didSelect: nil, previous: tab)
            }
        }
        scheduleSave()
    }

    func tab(for webView: WKWebView) -> Tab? {
        tabs.first { $0.webView === webView }
    }

    /// Neighbor in the same mode (private or not), for the sideways swipe on the handle.
    func neighbor(of tab: Tab, offset: Int) -> Tab? {
        let peers = tabs.filter { $0.isPrivate == tab.isPrivate }
        guard let i = peers.firstIndex(where: { $0 === tab }) else { return nil }
        let j = i + offset
        return peers.indices.contains(j) ? peers[j] : nil
    }

    // MARK: Web views

    private func makeWebView(for tab: Tab, configuration: WKWebViewConfiguration?) {
        let config = configuration ?? factory.makeConfiguration(isPrivate: tab.isPrivate)
        let webView = factory.makeWebView(configuration: config)
        tab.attach(webView)
        delegate?.tabManager(self, didCreateWebViewFor: tab)
        guard configuration == nil else { return }
        if let state = tab.record.interactionState {
            webView.interactionState = state  // restores back/forward list and scroll position, then loads
        } else if let url = tab.record.url {
            webView.load(URLRequest(url: url))
        }
    }

    private func trimLiveWebViews() {
        let live = tabs.filter { $0.webView != nil && $0 !== selected }
            .sorted { $0.record.lastActive > $1.record.lastActive }
        for tab in live.dropFirst(max(0, liveLimit - 1)) { tab.discardWebView() }
    }

    func didReceiveMemoryWarning() {
        for tab in tabs where tab !== selected { tab.discardWebView() }
    }

    /// After a filter-list update or a config change: re-attach lists everywhere.
    func reapplyContentRules() {
        for tab in tabs {
            guard let controller = tab.webView?.configuration.userContentController else { continue }
            let enabled = factory.config.config.isBlockingEnabled(forHost: tab.url?.host())
            factory.blocker.apply(to: controller, enabled: enabled)
            tab.blockingAttached = enabled
        }
    }

    func reinstallUserContent() {
        for tab in tabs {
            guard let controller = tab.webView?.configuration.userContentController else { continue }
            factory.userContent.install(into: controller)
        }
    }
}
