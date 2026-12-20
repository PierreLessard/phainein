import Foundation

/// Where everything lives.
///
/// `Documents/` is visible in the Files app (On My iPhone › Phainein) and holds what you edit:
///
///     config.json5         settings
///     scripts/*.js         user scripts
///     styles/*.css         user styles
///     Downloads/           downloaded files
///
/// `Application Support/Phainein/` holds what the app manages (session, blocker metadata).
enum AppFiles {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Phainein", isDirectory: true)

    static var config: URL { documents.appendingPathComponent("config.json5") }
    static var scripts: URL { documents.appendingPathComponent("scripts", isDirectory: true) }
    static var styles: URL { documents.appendingPathComponent("styles", isDirectory: true) }
    static var downloads: URL { documents.appendingPathComponent("Downloads", isDirectory: true) }
    static var session: URL { support.appendingPathComponent("session.plist") }
    static var blockerMetadata: URL { support.appendingPathComponent("blocker.json") }

    /// `shareddocuments://` opens the Files app at this app's folder.
    static var filesAppURL: URL? { URL(string: "shareddocuments://" + documents.path) }

    static func bootstrap() {
        let fm = FileManager.default
        for dir in [support, scripts, styles, downloads] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        writeIfMissing(scripts.appendingPathComponent("README.txt"), scriptsReadme)
        writeIfMissing(styles.appendingPathComponent("example.css"), exampleStyle)
    }

    private static func writeIfMissing(_ url: URL, _ text: String) {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static let scriptsReadme = """
    User scripts: one .js file per script. A header says where it runs; no header = every page.

    // ==UserScript==
    // @match    *://*.example.com/*        (repeatable; a bare host like example.com works too)
    // @exclude  *://example.com/login*     (repeatable)
    // @run-at   document-start             (default document-end)
    // @all-frames                          (default: main frame only)
    // ==/UserScript==

    User styles go in ../styles/*.css with the same keys in a /* ==UserStyle== ... ==/UserStyle== */ block.
    Files are re-read whenever you switch back to Phainein. Rename a file to .off to disable it.
    """

    static let exampleStyle = """
    /* ==UserStyle==
     * @match example.com
     * ==/UserStyle== */

    /* Applies only on example.com. Delete this file or rename it to .off. */
    body { font-family: -apple-system, system-ui; }
    """
}
