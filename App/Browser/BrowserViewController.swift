import UIKit
import WebKit
import PhaineinCore

/// The whole browser surface: one full-bleed web view plus chrome that only appears
/// when asked for.
///
/// Layout follows the horizontal size class, as Apple asks for iPhone Duo (there is no
/// "which display" API, and none is needed):
/// - compact (outer display): a single summon handle in the thumb corner
/// - regular (inner display): a slim vertical strip on the chosen edge
@MainActor
final class BrowserViewController: UIViewController {
    let env: AppEnvironment
    var tabs: TabManager { env.tabs }
    var config: PhaineinConfig { env.config.config }

    private let root = BrowserRootView()
    let webContainer = UIView()
    private let statusTint = UIView()
    let handle = SummonHandle()
    let strip = ControlStrip()
    private let sliver = UIView()
    let addressBar = AddressBar()
    private let dim = UIView()

    private var compactConstraints: [NSLayoutConstraint] = []
    private var regularConstraints: [NSLayoutConstraint] = []
    private var handleLeading: NSLayoutConstraint!
    private var handleTrailing: NSLayoutConstraint!
    private var stripLeading: NSLayoutConstraint!
    private var stripTrailing: NSLayoutConstraint!
    private var sliverLeading: NSLayoutConstraint!
    private var sliverTrailing: NSLayoutConstraint!
    private var addressCenterX: NSLayoutConstraint!
    private var addressMaxWidth: NSLayoutConstraint!

    private(set) var isAddressVisible = false
    private(set) var isChromeHidden = false
    private var observations: [NSKeyValueObservation] = []
    var lastScrollOffset: CGFloat = 0
    var scrollAccumulator: CGFloat = 0
    var activeDownloads: [WKDownload: URL] = [:]
    private var started = false

    init(env: AppEnvironment) {
        self.env = env
        super.init(nibName: nil, bundle: nil)
        env.tabs.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var isRegular: Bool { traitCollection.horizontalSizeClass == .regular }

    // MARK: Lifecycle

    override func loadView() { view = root }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        buildHierarchy()
        buildConstraints()
        wireChrome()
        applyLayoutConfig()
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _) in
            self.applySizeClass(animated: true)
        }
        applySizeClass(animated: false)
        root.onFoldChange = { [weak self] fold in self?.avoidFold(fold) }
    }

    /// Called once the environment has looked up compiled rule lists.
    func start(opening url: URL?) {
        guard !started else { return }
        started = true
        let restored = tabs.restore()
        if let url {
            open(url, inNewTab: restored)
        } else if !restored {
            // Nothing to show: a new tab opens straight into the address field.
            tabs.newTab(url: nil, isPrivate: false)
            showAddressBar()
        }
        refreshChrome()
    }

    /// After config.json5 or scripts changed in the Files app.
    func configDidChange() {
        applyLayoutConfig()
        refreshChrome()
        if let error = env.config.lastError, error != lastShownConfigError {
            lastShownConfigError = error
            let alert = UIAlertController(title: "config.json5 has an error", message: "\(error)\n\nThe previous settings stay in effect.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            presentFromTop(alert) {}
        }
    }
    private var lastShownConfigError: String?

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        tabs.didReceiveMemoryWarning()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard let color = statusTint.backgroundColor else { return .default }
        return color.isLight ? .darkContent : .lightContent
    }

    // MARK: Hierarchy

    private func buildHierarchy() {
        for v in [webContainer, statusTint, sliver, strip, handle, dim, addressBar] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        dim.alpha = 0
        dim.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(cancelAddress)))
        addressBar.alpha = 0
        addressBar.isHidden = true

        sliver.backgroundColor = UIColor.label.withAlphaComponent(0.35)
        sliver.layer.cornerRadius = 2
        sliver.alpha = 0
        let reveal = UITapGestureRecognizer(target: self, action: #selector(revealChrome))
        sliver.addGestureRecognizer(reveal)
        sliver.isUserInteractionEnabled = true
    }

    private func buildConstraints() {
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContainer.topAnchor.constraint(equalTo: view.topAnchor),
            webContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            // The status bar band takes the page's theme color, so the page reads as full screen.
            statusTint.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusTint.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusTint.topAnchor.constraint(equalTo: view.topAnchor),
            statusTint.bottomAnchor.constraint(equalTo: safe.topAnchor),

            dim.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dim.topAnchor.constraint(equalTo: view.topAnchor),
            dim.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            handle.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
            strip.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            sliver.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            sliver.widthAnchor.constraint(equalToConstant: 4),
            sliver.heightAnchor.constraint(equalToConstant: 48),
        ])
        handleLeading = handle.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16)
        handleTrailing = handle.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16)
        stripLeading = strip.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 8)
        stripTrailing = strip.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -8)
        sliverLeading = sliver.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3)
        sliverTrailing = sliver.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3)

        // Outer display: field sits on the keyboard, reachable by thumb.
        compactConstraints = [
            addressBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            addressBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            addressBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),
        ]
        // Inner display: field at the top, centered (or centered in one half when folded).
        addressCenterX = addressBar.centerXAnchor.constraint(equalTo: view.leadingAnchor)
        addressMaxWidth = addressBar.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        let preferred = addressBar.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.6)
        preferred.priority = .defaultHigh
        regularConstraints = [
            addressCenterX, addressMaxWidth, preferred,
            addressBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
        ]
    }

    private func wireChrome() {
        handle.onTap = { [weak self] in
            Haptics.tap()
            self?.showAddressBar()
        }
        handle.onSwipe = { [weak self] offset in self?.switchTab(by: offset) }
        handle.onSwipeUp = { [weak self] in
            Haptics.tap()
            self?.presentTabSwitcher()
        }
        handle.button.menu = makeMenu()

        strip.back.addAction(UIAction { [weak self] _ in self?.tabs.selected?.webView?.goBack() }, for: .primaryActionTriggered)
        strip.forward.addAction(UIAction { [weak self] _ in self?.tabs.selected?.webView?.goForward() }, for: .primaryActionTriggered)
        strip.address.addAction(UIAction { [weak self] _ in self?.showAddressBar() }, for: .primaryActionTriggered)
        strip.back.menu = makeHistoryMenu(back: true)
        strip.forward.menu = makeHistoryMenu(back: false)
        strip.tabs.menu = makeTabsMenu()
        strip.more.menu = makeMenu()

        addressBar.onSubmit = { [weak self] text in self?.submitAddress(text) }
        addressBar.onCancel = { [weak self] in self?.cancelAddress() }
    }

    // MARK: Layout modes

    func applyLayoutConfig() {
        Haptics.enabled = config.haptics
        let outer = config.layout.outer
        handleLeading.isActive = outer.handleSide == .leading
        handleTrailing.isActive = outer.handleSide == .trailing

        let leading = stripOnLeadingEdge
        stripLeading.isActive = leading
        stripTrailing.isActive = !leading
        sliverLeading.isActive = leading
        sliverTrailing.isActive = !leading
        view.setNeedsLayout()
    }

    private var stripOnLeadingEdge: Bool {
        switch config.layout.inner.stripEdge {
        case .leading: return true
        case .trailing: return false
        case .system:
            if #available(iOS 27.1, *) { return traitCollection.verticalBarEdge == .leading }
            return false
        }
    }

    private func applySizeClass(animated: Bool) {
        let regular = isRegular
        NSLayoutConstraint.deactivate(regular ? compactConstraints : regularConstraints)
        NSLayoutConstraint.activate(regular ? regularConstraints : compactConstraints)
        applyLayoutConfig()
        let changes = {
            self.handle.alpha = regular ? 0 : 1
            self.strip.alpha = regular && !self.isChromeHidden ? 1 : 0
            self.sliver.alpha = regular && self.isChromeHidden ? 1 : 0
            self.view.layoutIfNeeded()
        }
        handle.isHidden = false
        if animated {
            UIViewPropertyAnimator(duration: 0.35, dampingRatio: 0.9, animations: changes).startAnimation()
        } else {
            changes()
        }
        root.setNeedsUpdateConstraints()
    }

    private var foldFrame: CGRect?

    private func avoidFold(_ fold: CGRect?) {
        foldFrame = fold
        positionAddressBar()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        positionAddressBar()
    }

    /// Inner display: centered at the top, or, in the book pose, centered in the half on
    /// the strip's side so the field never sits in the crease.
    private func positionAddressBar() {
        let width = view.bounds.width
        guard width > 0 else { return }
        var center = width / 2
        var maxWidth: CGFloat = 560
        if let fold = foldFrame {
            let stripOnLeft = stripOnLeadingEdge == (view.effectiveUserInterfaceLayoutDirection == .leftToRight)
            let lower = stripOnLeft ? 0 : fold.maxX
            let upper = stripOnLeft ? fold.minX : width
            center = (lower + upper) / 2
            maxWidth = max(200, upper - lower - 32)
        }
        if addressCenterX.constant != center { addressCenterX.constant = center }
        if addressMaxWidth.constant != maxWidth { addressMaxWidth.constant = maxWidth }
    }

    // MARK: Chrome visibility

    func setChromeHidden(_ hidden: Bool) {
        guard hidden != isChromeHidden, !isAddressVisible else { return }
        isChromeHidden = hidden
        let regular = isRegular
        let fade = config.layout.outer.fadeWhileScrolling
        let edgeOffset: CGFloat = (stripOnLeadingEdge == (view.effectiveUserInterfaceLayoutDirection == .leftToRight)) ? -70 : 70
        let animator = UIViewPropertyAnimator(duration: 0.3, dampingRatio: 0.85) {
            if regular {
                self.strip.transform = hidden ? CGAffineTransform(translationX: edgeOffset, y: 0) : .identity
                self.strip.alpha = hidden ? 0 : 1
                self.sliver.alpha = hidden ? 1 : 0
            } else if fade {
                self.handle.alpha = hidden ? 0.35 : 1
            }
        }
        animator.isInterruptible = true
        animator.startAnimation()
    }

    @objc func revealChrome() {
        setChromeHidden(false)
    }

    // MARK: Address field

    func showAddressBar() {
        guard !isAddressVisible else { return }
        setChromeHidden(false)
        isAddressVisible = true
        addressBar.isHidden = false
        addressBar.glass.isPrivate = tabs.selected?.isPrivate ?? false
        addressBar.transform = CGAffineTransform(scaleX: 0.96, y: 0.96).translatedBy(x: 0, y: isRegular ? -8 : 8)
        addressBar.begin(with: tabs.selected?.url)
        UIViewPropertyAnimator(duration: 0.32, dampingRatio: 0.82) {
            self.dim.alpha = 1
            self.addressBar.alpha = 1
            self.addressBar.transform = .identity
            self.handle.alpha = 0
        }.startAnimation()
    }

    func hideAddressBar(clear: Bool) {
        guard isAddressVisible else { return }
        isAddressVisible = false
        addressBar.field.resignFirstResponder()
        let animator = UIViewPropertyAnimator(duration: 0.25, dampingRatio: 1) {
            self.dim.alpha = 0
            self.addressBar.alpha = 0
            self.addressBar.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
            self.handle.alpha = self.isRegular ? 0 : 1
        }
        animator.addCompletion { _ in
            guard !self.isAddressVisible else { return }
            self.addressBar.isHidden = true
            if clear { self.addressBar.reset() }
        }
        animator.startAnimation()
    }

    @objc func cancelAddress() {
        hideAddressBar(clear: true)
    }

    private func submitAddress(_ text: String) {
        guard let intent = env.config.config.inputClassifier().classify(text) else { return }
        hideAddressBar(clear: true)
        switch intent {
        case .load(let url):
            if tabs.selected == nil { tabs.newTab(url: nil, isPrivate: false) }
            load(url)
        case .openExternally(let url):
            UIApplication.shared.open(url)
        }
    }

    func load(_ url: URL) {
        guard let tab = tabs.selected, let webView = tab.webView else { return }
        prepareBlocking(for: tab, url: url)
        webView.load(URLRequest(url: url))
    }

    func open(_ url: URL, inNewTab: Bool) {
        if inNewTab || tabs.selected == nil {
            let isPrivate = tabs.selected?.isPrivate ?? false
            let tab = tabs.newTab(url: nil, isPrivate: isPrivate)
            prepareBlocking(for: tab, url: url)
            tab.webView?.load(URLRequest(url: url))
        } else {
            load(url)
        }
    }

    /// Attach or detach rule lists for the site about to load (per-site shields).
    func prepareBlocking(for tab: Tab, url: URL?) {
        guard let controller = tab.webView?.configuration.userContentController else { return }
        let wanted = config.isBlockingEnabled(forHost: url?.host())
        guard wanted != tab.blockingAttached else { return }
        env.blocker.apply(to: controller, enabled: wanted)
        tab.blockingAttached = wanted
    }

    // MARK: Tabs

    func switchTab(by offset: Int) {
        guard let current = tabs.selected, let next = tabs.neighbor(of: current, offset: offset) else { return }
        Haptics.step()
        tabs.select(next)
    }

    func refreshChrome() {
        let webView = tabs.selected?.webView
        strip.update(canGoBack: webView?.canGoBack ?? false, canGoForward: webView?.canGoForward ?? false,
                     tabCount: tabs.tabs.filter { $0.isPrivate == (tabs.selected?.isPrivate ?? false) }.count)
        let isPrivate = tabs.selected?.isPrivate ?? false
        handle.glass.isPrivate = isPrivate
        strip.glass.isPrivate = isPrivate
        updateStatusTint()
    }

    func updateStatusTint() {
        let webView = tabs.selected?.webView
        let color = webView?.themeColor ?? webView?.underPageBackgroundColor ?? .systemBackground
        // On the outer display the status bar sits on the side, and WebKit keeps the page out of
        // that margin, so the margin shows the web view's own background. Giving it the page's
        // colour too makes the page read as full screen, and keeps the bar's icons legible
        // (their style follows this colour, not the system appearance).
        statusTint.backgroundColor = color
        view.backgroundColor = color
        webView?.backgroundColor = color
        setNeedsStatusBarAppearanceUpdate()
    }

    private func show(_ tab: Tab?) {
        observations.removeAll()
        webContainer.subviews.forEach { $0.removeFromSuperview() }
        guard let tab, let webView = tab.webView else { refreshChrome(); return }
        webView.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            webView.topAnchor.constraint(equalTo: webContainer.topAnchor),
            webView.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
        ])
        lastScrollOffset = webView.scrollView.contentOffset.y
        observations = [
            webView.observe(\.themeColor) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateStatusTint() } },
            webView.observe(\.underPageBackgroundColor) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateStatusTint() } },
            webView.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.refreshChrome() } },
            webView.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.refreshChrome() } },
        ]
        setChromeHidden(false)
        refreshChrome()
    }
}

extension BrowserViewController: TabManagerDelegate {
    func tabManager(_ manager: TabManager, didCreateWebViewFor tab: Tab) {
        guard let webView = tab.webView else { return }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.scrollView.delegate = self
        tab.blockingAttached = config.blocking.enabled
    }

    func tabManager(_ manager: TabManager, didSelect tab: Tab?, previous: Tab?) {
        show(tab)
    }
}

extension UIColor {
    /// Relative luminance check, for picking the status bar style over a page color.
    var isLight: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return true }
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.6
    }
}
