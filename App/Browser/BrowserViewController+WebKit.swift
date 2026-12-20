import UIKit
import WebKit
import PhaineinCore

// MARK: - Navigation

extension BrowserViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }

        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
        let webSchemes: Set<String> = ["http", "https", "about", "data", "blob", "file", "javascript"]
        if !webSchemes.contains(scheme) {
            // mailto:, tel:, App Store and other app links go to the system.
            if navigationAction.navigationType == .linkActivated || navigationAction.targetFrame?.isMainFrame != false {
                _ = await UIApplication.shared.open(url)
            }
            return .cancel
        }

        // Per-site shields: attach or detach rule lists before the main document loads,
        // so every subresource of the new page sees the right state.
        if navigationAction.targetFrame?.isMainFrame == true, let tab = tabs.tab(for: webView) {
            prepareBlocking(for: tab, url: url)
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        Perf.firstPageCommitted()
        if webView === tabs.selected?.webView { refreshChrome() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        tabs.scheduleSave()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // iOS reclaimed the page's process. Reload the visible tab; others reload when shown.
        if webView === tabs.selected?.webView { webView.reload() }
    }

    /// HTTP auth (Basic, Digest, NTLM): ask. Everything else, including TLS server
    /// trust, gets WebKit's default handling.
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let method = challenge.protectionSpace.authenticationMethod
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM].contains(method) else {
            return (.performDefaultHandling, nil)
        }
        if challenge.previousFailureCount > 2 { return (.cancelAuthenticationChallenge, nil) }
        guard let credentials = await promptForCredentials(host: challenge.protectionSpace.host,
                                                           realm: challenge.protectionSpace.realm,
                                                           failed: challenge.previousFailureCount > 0) else {
            return (.cancelAuthenticationChallenge, nil)
        }
        return (.useCredential, URLCredential(user: credentials.0, password: credentials.1, persistence: .forSession))
    }
}

// MARK: - New windows, dialogs

extension BrowserViewController: WKUIDelegate {
    /// target=_blank links and window.open: a new tab, built from WebKit's configuration
    /// so `window.opener` keeps working (OAuth popups depend on it).
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let isPrivate = tabs.tab(for: webView)?.isPrivate ?? false
        let tab = tabs.newTab(url: navigationAction.request.url, isPrivate: isPrivate, configuration: configuration)
        return tab.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.tab(for: webView) { tabs.close(tab) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume() })
            presentFromTop(alert) { done.resume() }
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume(returning: true) })
            presentFromTop(alert) { done.resume(returning: false) }
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            let alert = UIAlertController(title: frame.securityOrigin.host, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
                done.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            presentFromTop(alert) { done.resume(returning: nil) }
        }
    }

    /// Presents, or calls `unavailable` if something else is already up (WebKit must
    /// always get its completion, or the page hangs).
    func presentFromTop(_ controller: UIViewController, unavailable: () -> Void) {
        guard presentedViewController == nil, view.window != nil else { unavailable(); return }
        present(controller, animated: true)
    }

    func promptForCredentials(host: String, realm: String?, failed: Bool) async -> (String, String)? {
        await withCheckedContinuation { (done: CheckedContinuation<(String, String)?, Never>) in
            let message = [realm, failed ? "Those credentials didn't work." : nil].compactMap { $0 }.joined(separator: "\n")
            let alert = UIAlertController(title: "Sign in to \(host)", message: message.isEmpty ? nil : message, preferredStyle: .alert)
            alert.addTextField {
                $0.placeholder = "User name"
                $0.textContentType = .username
                $0.autocapitalizationType = .none
            }
            alert.addTextField {
                $0.placeholder = "Password"
                $0.textContentType = .password
                $0.isSecureTextEntry = true
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "Sign In", style: .default) { [weak alert] _ in
                let fields = alert?.textFields ?? []
                done.resume(returning: (fields.first?.text ?? "", fields.last?.text ?? ""))
            })
            presentFromTop(alert) { done.resume(returning: nil) }
        }
    }
}

// MARK: - Downloads

extension BrowserViewController: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let fm = FileManager.default
        let base = AppFiles.downloads
        let name = (suggestedFilename as NSString).deletingPathExtension
        let ext = (suggestedFilename as NSString).pathExtension
        var candidate = base.appendingPathComponent(suggestedFilename)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = base.appendingPathComponent(ext.isEmpty ? "\(name) \(n)" : "\(name) \(n).\(ext)")
            n += 1
        }
        activeDownloads[download] = candidate
        return candidate
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = activeDownloads.removeValue(forKey: download) else { return }
        Haptics.tap()
        // Offer the file right away (open in another app, save elsewhere, AirDrop...).
        let share = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = isAddressVisible ? addressBar : view
        presentFromTop(share) {}
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        activeDownloads.removeValue(forKey: download)
        let alert = UIAlertController(title: "Download failed", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presentFromTop(alert) {}
    }
}

// MARK: - Scroll: auto-hide chrome

extension BrowserViewController: UIScrollViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        lastScrollOffset = scrollView.contentOffset.y
        scrollAccumulator = 0
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.isDragging || scrollView.isDecelerating else { return }
        let y = scrollView.contentOffset.y
        let delta = y - lastScrollOffset
        lastScrollOffset = y
        // Reset when direction flips so small jitters don't toggle anything.
        if (delta > 0) != (scrollAccumulator > 0) { scrollAccumulator = 0 }
        scrollAccumulator += delta

        let atTop = y <= -scrollView.adjustedContentInset.top + 4
        let autoHide = traitCollection.horizontalSizeClass == .regular ? config.layout.inner.autoHide : true
        if atTop || scrollAccumulator < -24 {
            setChromeHidden(false)
        } else if autoHide && scrollAccumulator > 24 {
            setChromeHidden(true)
        }
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        setChromeHidden(false)
        return true
    }
}
