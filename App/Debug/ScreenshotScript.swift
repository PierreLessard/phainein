#if DEBUG
import UIKit

/// Debug builds only: drives the app into a known state from launch arguments, so CI can
/// take screenshots in the simulator (scripts/screenshots.sh). Release builds don't have it.
///
///   -PhaineinOpen  "url1,url2,…"   loads url1 in the current tab, the rest in new tabs
///   -PhaineinShow  address|tabs    summons the address field or the tab switcher
///   -PhaineinType  "text"          text already typed into the address field
extension BrowserViewController {
    func runScreenshotScript() {
        let defaults = UserDefaults.standard
        if let list = defaults.string(forKey: "PhaineinOpen") {
            if isAddressVisible { hideAddressBar(clear: true) }
            let urls = list.split(separator: ",").compactMap { URL(string: String($0)) }
            for (index, url) in urls.enumerated() {
                open(url, inNewTab: index > 0 || tabs.selected?.url != nil)
            }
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
