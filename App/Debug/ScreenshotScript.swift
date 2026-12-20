#if DEBUG
import UIKit

/// Debug builds only: drives the app into a known state from launch arguments, so CI can
/// take screenshots in the simulator (scripts/screenshots.sh). Release builds don't have it.
///
///   -PhaineinOpen  "url1,url2,…"   opens each in its own tab; the last stays selected
///   -PhaineinShow  address|tabs    summons the address field or the tab switcher
///   -PhaineinType  "text"          text already typed into the address field
enum ScreenshotScript {
    /// The pages to open, from -PhaineinOpen.
    static var urls: [URL] {
        (UserDefaults.standard.string(forKey: "PhaineinOpen") ?? "")
            .split(separator: ",").compactMap { URL(string: String($0)) }
    }
}

extension BrowserViewController {
    /// Runs after start(opening:), which already opened the first URL.
    func runScreenshotScript() {
        let defaults = UserDefaults.standard
        for url in ScreenshotScript.urls.dropFirst() {
            open(url, inNewTab: true)
        }
        guard let show = defaults.string(forKey: "PhaineinShow") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            switch show {
            case "address":
                if let typed = defaults.string(forKey: "PhaineinType") { addressBar.field.text = typed }
                showAddressBar()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                    let field = addressBar.field
                    field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
                }
            case "tabs":
                presentTabSwitcher()
            default:
                break
            }
        }
    }
}
#endif
