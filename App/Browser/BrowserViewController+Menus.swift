import UIKit
import SwiftUI
import WebKit
import PhaineinCore

/// Menus are rebuilt each time they open (UIDeferredMenuElement.uncached), so they
/// always show the current page, tabs and shield state. One menu replaces a toolbar.
extension BrowserViewController {
    func makeMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuElements() ?? [])
        }])
    }

    func makeTabsMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.tabElements() ?? [])
        }])
    }

    func makeHistoryMenu(back: Bool) -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let webView = self?.tabs.selected?.webView else { completion([]); return }
            let list = webView.backForwardList
            let items = back ? Array(list.backList.reversed()) : list.forwardList
            completion(items.prefix(15).map { item in
                UIAction(title: item.title?.isEmpty == false ? item.title! : item.url.phaineinDisplayHost,
                         subtitle: item.url.phaineinDisplayHost) { _ in webView.go(to: item) }
            })
        }])
    }

    private func menuElements() -> [UIMenuElement] {
        let tab = tabs.selected
        let webView = tab?.webView
        let host = webView?.url?.host()

        let newTabs = UIMenu(options: .displayInline, children: [
            UIAction(title: "New Tab", image: UIImage(systemName: "plus.square")) { [weak self] _ in self?.newTab(isPrivate: false) },
            UIAction(title: "New Private Tab", image: UIImage(systemName: "hand.raised.square")) { [weak self] _ in self?.newTab(isPrivate: true) },
            UIAction(title: "Tabs", image: UIImage(systemName: "square.on.square")) { [weak self] _ in self?.presentTabSwitcher() },
        ])

        var pageActions: [UIMenuElement] = []
        if let webView, let url = webView.url {
            pageActions = [
                UIAction(title: "Share", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.share(url) },
                UIAction(title: "Find on Page", image: UIImage(systemName: "text.magnifyingglass")) { _ in
                    webView.findInteraction?.presentFindNavigator(showingReplace: false)
                },
                UIAction(title: "Reload", image: UIImage(systemName: "arrow.clockwise")) { _ in webView.reload() },
                UIAction(title: "Close Tab", image: UIImage(systemName: "xmark.square"), attributes: .destructive) { [weak self] _ in
                    if let tab { self?.tabs.close(tab) }
                },
            ]
        }

        var shields: [UIMenuElement] = []
        if let host, config.blocking.enabled {
            let on = config.isBlockingEnabled(forHost: host)
            shields.append(UIAction(
                title: on ? "Blocking On for \(URL(string: "https://\(host)")?.phaineinDisplayHost ?? host)" : "Blocking Off for \(host)",
                subtitle: env.blocker.summary,
                image: UIImage(systemName: on ? "shield.lefthalf.filled" : "shield.slash"),
                state: on ? .on : .off) { [weak self] _ in self?.toggleBlocking(host: host) })
        }
        shields.append(UIAction(title: "Update Filter Lists", image: UIImage(systemName: "arrow.triangle.2.circlepath")) { [weak self] _ in
            guard let self else { return }
            Task { await self.env.refreshFilterLists(force: true) }
        })
        shields.append(UIAction(title: "Edit Config & Scripts", subtitle: "Opens the Phainein folder in Files", image: UIImage(systemName: "folder")) { _ in
            if let url = AppFiles.filesAppURL { UIApplication.shared.open(url) }
        })

        return [newTabs,
                UIMenu(options: .displayInline, children: pageActions),
                UIMenu(options: .displayInline, children: shields)]
    }

    private func tabElements() -> [UIMenuElement] {
        let current = tabs.selected
        let isPrivate = current?.isPrivate ?? false
        let peers = tabs.tabs.filter { $0.isPrivate == isPrivate }
        let items: [UIMenuElement] = peers.map { tab in
            UIAction(title: tab.title, subtitle: tab.url?.phaineinDisplayHost, state: tab === current ? .on : .off) { [weak self] _ in
                self?.tabs.select(tab)
            }
        }
        return [
            UIMenu(options: .displayInline, children: [
                UIAction(title: isPrivate ? "New Private Tab" : "New Tab", image: UIImage(systemName: "plus")) { [weak self] _ in
                    self?.newTab(isPrivate: isPrivate)
                },
                UIAction(title: isPrivate ? "Leave Private Tabs" : "Private Tabs", image: UIImage(systemName: "hand.raised")) { [weak self] _ in
                    self?.switchMode(toPrivate: !isPrivate)
                },
            ]),
            UIMenu(options: .displayInline, children: items),
        ]
    }

    func newTab(isPrivate: Bool) {
        tabs.newTab(url: nil, isPrivate: isPrivate)
        showAddressBar()
    }

    func switchMode(toPrivate: Bool) {
        if let target = tabs.tabs.filter({ $0.isPrivate == toPrivate }).max(by: { $0.record.lastActive < $1.record.lastActive }) {
            tabs.select(target)
        } else {
            newTab(isPrivate: toPrivate)
        }
    }

    func toggleBlocking(host: String) {
        let enabled = config.isBlockingEnabled(forHost: host)
        env.config.update { $0.setBlocking(!enabled, forHost: host) }
        if let tab = tabs.selected {
            prepareBlocking(for: tab, url: tab.url)
            tab.webView?.reload()
        }
        Haptics.tap()
    }

    func share(_ url: URL) {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = view
        present(controller, animated: true)
    }

    // MARK: Tab switcher (minimal for the walking skeleton)

    func presentTabSwitcher() {
        guard presentedViewController == nil else { return }
        let isPrivate = tabs.selected?.isPrivate ?? false
        let model = TabListModel(tabs: tabs, isPrivate: isPrivate)
        let host = UIHostingController(rootView: TabListView(model: model, dismiss: { [weak self] in
            self?.dismiss(animated: true)
            self?.refreshChrome()
        }, newTab: { [weak self] priv in
            self?.dismiss(animated: true) { self?.newTab(isPrivate: priv) }
        }))
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }
}

@MainActor
final class TabListModel: ObservableObject {
    let manager: TabManager
    @Published var isPrivate: Bool
    @Published private(set) var version = 0

    init(tabs: TabManager, isPrivate: Bool) {
        manager = tabs
        self.isPrivate = isPrivate
    }

    var visible: [Tab] { manager.tabs.filter { $0.isPrivate == isPrivate } }
    func select(_ tab: Tab) { manager.select(tab) }
    func close(_ tab: Tab) { manager.close(tab); version += 1 }
}

struct TabListView: View {
    @ObservedObject var model: TabListModel
    let dismiss: () -> Void
    let newTab: (Bool) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.visible, id: \.id) { tab in
                    Button {
                        model.select(tab)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tab.title).lineLimit(1)
                            Text(tab.url?.phaineinDisplayHost ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(tab === model.manager.selected ? Color.accentColor.opacity(0.15) : nil)
                    .swipeActions { Button("Close", role: .destructive) { model.close(tab) } }
                }
            }
            .id(model.version)
            .navigationTitle(model.isPrivate ? "Private Tabs" : "Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Picker("Mode", selection: $model.isPrivate) {
                        Text("Tabs").tag(false)
                        Text("Private").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newTab(model.isPrivate) } label: { Label("New Tab", systemImage: "plus") }
                }
            }
        }
    }
}
