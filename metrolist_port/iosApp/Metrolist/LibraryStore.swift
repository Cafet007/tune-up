import Foundation
import Shared

/// Persistable copy of a `SearchItem` (the Kotlin type isn't Codable).
struct SongRecord: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let artists: String
    let album: String?
    let duration: String?
    let thumbnailUrl: String?

    init(_ item: SearchItem) {
        id = item.id
        title = item.title
        artists = item.artists
        album = item.album
        duration = item.duration
        thumbnailUrl = item.thumbnailUrl
    }

    var searchItem: SearchItem {
        SearchItem(
            id: id,
            title: title,
            artists: artists,
            album: album,
            duration: duration,
            thumbnailUrl: thumbnailUrl,
            explicit: false
        )
    }
}

/// The queue and position to restore on next launch.
struct SavedSession: Codable {
    let queue: [SongRecord]
    let index: Int
    let position: Double
}

/// Liked songs, play history, and the last playback session, stored as JSON in
/// `Application Support/Library/`.
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    /// Newest first.
    @Published private(set) var liked: [SongRecord] = []
    /// Newest first, de-duplicated, capped at `maxRecent`.
    @Published private(set) var recent: [SongRecord] = []

    private static let maxRecent = 100
    private let directory: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        liked = Self.read([SongRecord].self, from: likedURL) ?? []
        recent = Self.read([SongRecord].self, from: recentURL) ?? []
    }

    // MARK: Likes

    func isLiked(_ id: String) -> Bool {
        liked.contains { $0.id == id }
    }

    func toggleLike(_ item: SearchItem) {
        if isLiked(item.id) {
            liked.removeAll { $0.id == item.id }
        } else {
            liked.insert(SongRecord(item), at: 0)
        }
        Self.write(liked, to: likedURL)
    }

    // MARK: History

    func recordPlay(_ item: SearchItem) {
        recent.removeAll { $0.id == item.id }
        recent.insert(SongRecord(item), at: 0)
        if recent.count > Self.maxRecent {
            recent.removeLast(recent.count - Self.maxRecent)
        }
        Self.write(recent, to: recentURL)
    }

    func removeFromHistory(_ id: String) {
        recent.removeAll { $0.id == id }
        Self.write(recent, to: recentURL)
    }

    func clearHistory() {
        recent = []
        Self.write(recent, to: recentURL)
    }

    // MARK: Session

    func saveSession(queue: [SearchItem], index: Int, position: Double) {
        guard !queue.isEmpty else {
            try? FileManager.default.removeItem(at: sessionURL)
            return
        }
        let session = SavedSession(
            queue: queue.map(SongRecord.init),
            index: index,
            position: position.isFinite ? max(0, position) : 0
        )
        Self.write(session, to: sessionURL)
    }

    func loadSession() -> SavedSession? {
        guard let session = Self.read(SavedSession.self, from: sessionURL),
              session.queue.indices.contains(session.index) else { return nil }
        return session
    }

    // MARK: Storage

    private var likedURL: URL { directory.appendingPathComponent("liked.json") }
    private var recentURL: URL { directory.appendingPathComponent("recent.json") }
    private var sessionURL: URL { directory.appendingPathComponent("session.json") }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        do {
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            NSLog("[MetrolistLibrary] write \(url.lastPathComponent) failed: \(error.localizedDescription)")
        }
    }
}

/// User-facing settings, backed by UserDefaults so they're readable from any thread.
enum AppSettings {
    static let streamQualityKey = "streamQuality"

    enum StreamQuality: String, CaseIterable, Identifiable {
        case high
        case dataSaver

        var id: String { rawValue }

        var label: String {
            switch self {
            case .high: return "High (128 kbps)"
            case .dataSaver: return "Data Saver (48 kbps)"
            }
        }
    }

    static var streamQuality: StreamQuality {
        UserDefaults.standard.string(forKey: streamQualityKey).flatMap(StreamQuality.init(rawValue:)) ?? .high
    }
}
