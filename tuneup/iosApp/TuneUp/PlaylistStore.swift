import Foundation
import Shared

/// A user playlist. Imported YouTube playlists keep their `source` so they can be refreshed.
struct Playlist: Codable, Identifiable, Equatable {
    struct Source: Codable, Equatable {
        /// The YouTube `list=` id.
        let listId: String
        /// The title on YouTube (the playlist's own name can be changed).
        var title: String
        var author: String?
        /// Auto-generated Mix (`RD…`): a refresh returns a different selection of songs.
        var isMix: Bool
        var refreshedAt: Date
    }

    let id: UUID
    var name: String
    /// In play order. A song appears at most once.
    var songs: [SongRecord]
    var source: Source?
    let createdAt: Date
    var updatedAt: Date

    var items: [SearchItem] { songs.map(\.searchItem) }

    var sourceURL: URL? {
        source.flatMap { URL(string: "https://www.youtube.com/playlist?list=\($0.listId)") }
    }
}

/// User playlists, stored as JSON in `Application Support/Library/playlists.json`.
@MainActor
final class PlaylistStore: ObservableObject {
    static let shared = PlaylistStore()

    /// Most recently changed first.
    @Published private(set) var playlists: [Playlist] = []
    /// Set to ask the Library to show a playlist (e.g. after an import from a debug hook).
    @Published var revealRequest: UUID?

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Library", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("playlists.json")
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Playlist].self, from: data) {
            playlists = saved
        }
    }

    func playlist(_ id: UUID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    // MARK: Create / rename / delete

    @discardableResult
    func create(name: String, songs: [SearchItem] = [], source: Playlist.Source? = nil) -> Playlist {
        let now = Date()
        let playlist = Playlist(
            id: UUID(),
            name: Self.cleanName(name, fallback: defaultName()),
            songs: Self.unique(songs.map(SongRecord.init)),
            source: source,
            createdAt: now,
            updatedAt: now
        )
        playlists.insert(playlist, at: 0)
        save()
        return playlist
    }

    func rename(_ id: UUID, to name: String) {
        update(id) { $0.name = Self.cleanName(name, fallback: $0.name) }
    }

    func delete(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        save()
    }

    /// Name for a new playlist: "My Playlist", "My Playlist 2", …
    func defaultName() -> String {
        let names = Set(playlists.map(\.name))
        if !names.contains("My Playlist") { return "My Playlist" }
        var number = 2
        while names.contains("My Playlist \(number)") { number += 1 }
        return "My Playlist \(number)"
    }

    // MARK: Songs

    func contains(_ songId: String, in id: UUID) -> Bool {
        playlist(id)?.songs.contains { $0.id == songId } ?? false
    }

    /// Appends `item` unless it's already in the playlist. Returns whether it was added.
    @discardableResult
    func add(_ item: SearchItem, to id: UUID) -> Bool {
        guard !contains(item.id, in: id) else { return false }
        update(id) { $0.songs.append(SongRecord(item)) }
        return true
    }

    func remove(atOffsets offsets: IndexSet, from id: UUID) {
        update(id) { $0.songs.remove(atOffsets: offsets) }
    }

    func remove(songId: String, from id: UUID) {
        update(id) { $0.songs.removeAll { $0.id == songId } }
    }

    func move(fromOffsets offsets: IndexSet, toOffset destination: Int, in id: UUID) {
        update(id) { $0.songs.move(fromOffsets: offsets, toOffset: destination) }
    }

    // MARK: YouTube

    /// Saves a fetched YouTube playlist as a new local playlist.
    @discardableResult
    func importPlaylist(_ remote: YouTubePlaylist) -> Playlist {
        create(name: remote.title, songs: remote.items, source: Self.source(from: remote))
    }

    /// Replaces the songs with a fresh copy from YouTube. Keeps the local name.
    func refresh(_ id: UUID, from remote: YouTubePlaylist) {
        update(id) {
            $0.songs = Self.unique(remote.items.map(SongRecord.init))
            $0.source = Self.source(from: remote)
        }
    }

    // MARK: Storage

    private func update(_ id: UUID, _ change: (inout Playlist) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        var playlist = playlists[index]
        change(&playlist)
        playlist.updatedAt = Date()
        playlists.remove(at: index)
        playlists.insert(playlist, at: 0)
        save()
    }

    private func save() {
        do {
            try JSONEncoder().encode(playlists).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("[TuneUpLibrary] write playlists.json failed: \(error.localizedDescription)")
        }
    }

    private static func source(from remote: YouTubePlaylist) -> Playlist.Source {
        Playlist.Source(
            listId: remote.listId,
            title: remote.title,
            author: remote.author,
            isMix: remote.isMix,
            refreshedAt: Date()
        )
    }

    private static func unique(_ songs: [SongRecord]) -> [SongRecord] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.id).inserted }
    }

    private static func cleanName(_ name: String, fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(300))
    }
}

/// Fetches YouTube playlists through the shared `PlaylistService`.
enum PlaylistImporter {
    private static let service = PlaylistService()

    /// True when the text looks like a YouTube playlist link or list id.
    static func isPlaylistLink(_ text: String) -> Bool {
        PlaylistLinkParser.shared.isPlaylistLink(input: text)
    }

    static func fetch(_ link: String) async throws -> YouTubePlaylist {
        try await withCheckedThrowingContinuation { continuation in
            service.fetch(
                link: link,
                onSuccess: { continuation.resume(returning: $0) },
                onFailure: { continuation.resume(throwing: ImportError(message: $0)) },
                onLog: { NSLog("[TuneUpPlaylist] \($0)") }
            )
        }
    }

    struct ImportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}
