import Foundation
import PhaineinCore

/// Owns `config.json5`. Reads it at launch and whenever the app returns to the
/// foreground and the file changed; writes it only when a setting changes in the app.
@MainActor
final class ConfigStore {
    private(set) var config = PhaineinConfig()
    /// Last parse error, shown once; the previous good config stays in effect.
    private(set) var lastError: String?
    let fileURL: URL
    private var loadedModificationDate: Date?

    init(fileURL: URL) {
        self.fileURL = fileURL
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            write(PhaineinConfig())
        }
        _ = reloadIfChanged()
    }

    /// Returns true if the config was re-read and differs.
    @discardableResult
    func reloadIfChanged() -> Bool {
        let modified = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate]) as? Date
        guard modified != loadedModificationDate else { return false }
        loadedModificationDate = modified
        do {
            let data = try Data(contentsOf: fileURL)
            let parsed = try ConfigFile.parse(data)
            lastError = nil
            guard parsed != config else { return false }
            config = parsed
            return true
        } catch {
            lastError = "\(error)"
            return false
        }
    }

    func update(_ change: (inout PhaineinConfig) -> Void) {
        var next = config
        change(&next)
        guard next != config else { return }
        config = next
        write(next)
    }

    private func write(_ config: PhaineinConfig) {
        try? ConfigFile.render(config).write(to: fileURL, atomically: true, encoding: .utf8)
        loadedModificationDate = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate]) as? Date
    }
}
