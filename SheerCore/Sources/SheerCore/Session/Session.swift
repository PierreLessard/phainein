import Foundation

/// A saved tab. `interactionState` is WKWebView's opaque blob (back/forward list,
/// scroll position, form state), stored as-is.
public struct TabRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var url: URL?
    public var title: String
    public var isPrivate: Bool
    public var interactionState: Data?
    public var lastActive: Date

    public init(id: UUID = UUID(), url: URL?, title: String = "", isPrivate: Bool = false,
                interactionState: Data? = nil, lastActive: Date = Date()) {
        self.id = id
        self.url = url
        self.title = title
        self.isPrivate = isPrivate
        self.interactionState = interactionState
        self.lastActive = lastActive
    }
}

public struct SessionSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var tabs: [TabRecord]
    public var selectedTabID: UUID?

    public init(tabs: [TabRecord], selectedTabID: UUID?) {
        self.version = Self.currentVersion
        self.tabs = tabs
        self.selectedTabID = selectedTabID
    }

    public static let empty = SessionSnapshot(tabs: [], selectedTabID: nil)

    /// What goes to disk: private tabs never do, and only the newest `limit` tabs keep
    /// their (potentially large) interaction state.
    public func persistable(stateLimit: Int = 30) -> SessionSnapshot {
        var kept = tabs.filter { !$0.isPrivate }
        let recent = Set(kept.sorted { $0.lastActive > $1.lastActive }.prefix(stateLimit).map(\.id))
        for i in kept.indices where !recent.contains(kept[i].id) {
            kept[i].interactionState = nil
        }
        let selected = kept.contains { $0.id == selectedTabID } ? selectedTabID : kept.max { $0.lastActive < $1.lastActive }?.id
        return SessionSnapshot(tabs: kept, selectedTabID: selected)
    }
}

/// Saves the session atomically, and survives anything on read: a missing,
/// truncated, corrupt or future-version file yields an empty session (the bad file
/// is kept beside it for inspection) rather than a crash loop at launch.
public struct SessionStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public func save(_ snapshot: SessionSnapshot) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary  // compact, and fast for the Data blobs
        let data = try encoder.encode(snapshot.persistable())
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic])
    }

    public enum LoadResult: Equatable, Sendable {
        case restored(SessionSnapshot)
        case none
        case discarded(reason: String)
    }

    public func load() -> LoadResult {
        guard let data = try? Data(contentsOf: fileURL) else { return .none }
        do {
            let snapshot = try PropertyListDecoder().decode(SessionSnapshot.self, from: data)
            guard snapshot.version <= SessionSnapshot.currentVersion else {
                quarantine()
                return .discarded(reason: "session version \(snapshot.version) is newer than this build")
            }
            return .restored(snapshot)
        } catch {
            quarantine()
            return .discarded(reason: "unreadable session file: \(error)")
        }
    }

    private func quarantine() {
        let bad = fileURL.appendingPathExtension("bad")
        try? FileManager.default.removeItem(at: bad)
        try? FileManager.default.moveItem(at: fileURL, to: bad)
    }
}
