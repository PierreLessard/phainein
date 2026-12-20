import Foundation
import WebKit
import PhaineinCore

/// Reads `scripts/*.js` and `styles/*.css` from the Files folder and turns them into
/// WKUserScripts. Site matching is done by PhaineinCore's URL guard inside each script.
@MainActor
final class UserContentLoader {
    private(set) var items: [UserContentItem] = []
    private let scriptsDir: URL
    private let stylesDir: URL
    private var fingerprint = ""

    init(scriptsDir: URL, stylesDir: URL) {
        self.scriptsDir = scriptsDir
        self.stylesDir = stylesDir
    }

    /// Re-reads the folders if any file was added, removed or modified.
    func reloadIfChanged() -> Bool {
        let files = listing(scriptsDir, ext: "js") + listing(stylesDir, ext: "css")
        let print = files.map { "\($0.url.lastPathComponent)@\($0.modified.timeIntervalSince1970)" }.joined(separator: "|")
        guard print != fingerprint else { return false }
        fingerprint = print
        items = files.compactMap { file in
            guard let source = try? String(contentsOf: file.url, encoding: .utf8) else { return nil }
            let kind: UserContentItem.Kind = file.url.pathExtension == "css" ? .style : .script
            return UserContentItem(name: file.url.lastPathComponent, kind: kind, source: source)
        }
        return true
    }

    func install(into controller: WKUserContentController) {
        controller.removeAllUserScripts()
        for item in items {
            controller.addUserScript(WKUserScript(
                source: item.wrappedJavaScript(),
                injectionTime: item.runAt == .documentStart ? .atDocumentStart : .atDocumentEnd,
                forMainFrameOnly: !item.allFrames))
        }
    }

    private func listing(_ dir: URL, ext: String) -> [(url: URL, modified: Date)] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { $0.pathExtension == ext }
            .map { (url: $0, modified: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }
}
