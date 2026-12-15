import AVFoundation
import Foundation
import Shared
import SwiftUI

/// A song saved for offline playback. The list is stored in `Application Support/Downloads/index.json`
/// with artwork next to it as `<videoId>.jpg`. The audio is in the Files folder (see `SongFiles`).
struct DownloadedSong: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let artists: String
    let album: String?
    let duration: String?
    let thumbnailUrl: String?
    var byteCount: Int64
    let downloadedAt: Date
    /// True once the DASH (fragmented MP4) download has been rewritten as a plain .m4a.
    /// AVPlayer misreads fragmented files' duration (2x–4x too long) and can't seek them reliably.
    var remuxed: Bool? = nil
    /// True once title, artist and artwork are stored inside the audio file.
    var tagged: Bool? = nil
    /// Path inside `SongFiles.folder`. Nil while the audio is still in the app's private folder
    /// as `<videoId>.m4a` (downloaded by an older version, or the move failed).
    var filePath: String? = nil

    var subtitle: String {
        [artists, album, duration]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: " • ")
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

enum DownloadState: Equatable {
    case downloading(progress: Double)
    case failed(message: String)
}

enum DownloadError: LocalizedError {
    case resolve(String)
    case invalidURL
    case http(Int)
    case incomplete(expected: Int64, received: Int64)

    var errorDescription: String? {
        switch self {
        case .resolve(let message): return message
        case .invalidURL: return "Invalid audio URL"
        case .http(let code): return "Download failed (HTTP \(code))"
        case .incomplete(let expected, let received): return "Download incomplete (\(received) of \(expected) bytes)"
        }
    }
}

@MainActor
final class DownloadManager: ObservableObject {
    static let shared = DownloadManager()

    /// Completed downloads, newest first.
    @Published private(set) var songs: [DownloadedSong] = []
    /// In-progress or failed downloads, keyed by video id.
    @Published private(set) var states: [String: DownloadState] = [:]

    private let resolver = PlaybackResolverService()
    private var tasks: [String: Task<Void, Never>] = [:]
    /// Songs waiting for a free download slot, oldest first.
    private var waiting: [SearchItem] = []
    /// A playlist download is many songs; a few at a time keeps each one fast and avoids
    /// hammering YouTube.
    private static let maxConcurrentDownloads = 3
    private let directory: URL

    private static let chunkSize: Int64 = 1 << 20
    private static let maxAttemptsPerChunk = 3

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var directory = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Re-downloadable content: keep it out of iCloud backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        self.directory = directory
        loadIndex()
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { DownloadManager.shared.syncWithFilesFolder() }
        }
    }

    // MARK: - Queries

    func isDownloaded(_ id: String) -> Bool {
        songs.contains { $0.id == id }
    }

    /// Local audio file for a downloaded song, if it's still on disk.
    func localAudioURL(for id: String) -> URL? {
        guard let song = songs.first(where: { $0.id == id }) else { return nil }
        let url = audioURL(for: song)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func localArtworkURL(for id: String) -> URL? {
        let url = artworkURL(for: id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var totalBytes: Int64 {
        songs.reduce(0) { $0 + $1.byteCount }
    }

    // MARK: - Actions

    /// True while a song is downloading or waiting its turn in the download queue.
    func isInProgress(_ id: String) -> Bool {
        if case .downloading = states[id] { return true }
        return false
    }

    func download(_ item: SearchItem) {
        let id = item.id
        guard !isDownloaded(id), tasks[id] == nil, !waiting.contains(where: { $0.id == id }) else { return }
        // Queued songs show as "downloading at 0%" until a slot frees up.
        states[id] = .downloading(progress: 0)
        if tasks.count >= Self.maxConcurrentDownloads {
            waiting.append(item)
            NSLog("[TuneUpDownload] queued id=\(id) waiting=\(waiting.count)")
            return
        }
        start(item)
    }

    /// Downloads every song in `items` that isn't saved yet. Songs already downloaded or
    /// already downloading are skipped; failed ones are retried. Returns how many were added.
    @discardableResult
    func downloadAll(_ items: [SearchItem]) -> Int {
        var seen = Set<String>()
        var added = 0
        for item in items where seen.insert(item.id).inserted {
            if isDownloaded(item.id) || isInProgress(item.id) { continue }
            download(item)
            added += 1
        }
        NSLog("[TuneUpDownload] downloadAll requested=\(items.count) added=\(added)")
        return added
    }

    private func startWaitingDownloads() {
        while tasks.count < Self.maxConcurrentDownloads, !waiting.isEmpty {
            start(waiting.removeFirst())
        }
    }

    private func start(_ item: SearchItem) {
        let id = item.id
        NSLog("[TuneUpDownload] start id=\(id) title=\(item.title)")

        tasks[id] = Task { [weak self] in
            guard let self else { return }
            do {
                let partURL = self.privateAudioURL(for: id).appendingPathExtension("part")
                // One automatic retry with a fresh stream URL: a burst of downloads (Download
                // All) occasionally hits a transient network or throttling error.
                var attempt = 0
                var fetched: (PlaybackResolveResult, Int64)?
                while fetched == nil {
                    do {
                        let result = try await self.resolveAudio(videoId: id)
                        guard let url = URL(string: result.streamUrl) else { throw DownloadError.invalidURL }
                        let expected = result.contentLengthText.flatMap { Int64($0) }
                        let bytes = try await Self.fetch(
                            url: url,
                            userAgent: result.streamUserAgent,
                            expectedLength: expected,
                            destination: partURL,
                            onProgress: { progress in
                                Task { @MainActor [weak self] in
                                    guard case .downloading = self?.states[id] else { return }
                                    self?.states[id] = .downloading(progress: progress)
                                }
                            }
                        )
                        fetched = (result, bytes)
                    } catch where !(error is CancellationError) && attempt == 0 {
                        attempt += 1
                        NSLog("[TuneUpDownload] retrying id=\(id) after: \(error.localizedDescription)")
                        try? FileManager.default.removeItem(at: partURL)
                        try await Task.sleep(for: .seconds(2))
                    }
                }
                guard let (result, bytes) = fetched else { throw DownloadError.invalidURL }

                // Finish the file privately, so only complete songs show up in Files.
                let finishedURL = self.privateAudioURL(for: id)
                try? FileManager.default.removeItem(at: finishedURL)
                try FileManager.default.moveItem(at: partURL, to: finishedURL)
                await self.saveArtwork(from: item.thumbnailUrl, id: id)
                let remuxed = await Self.remux(fileAt: finishedURL, tags: SongFiles.tags(
                    title: item.title, artists: item.artists, album: item.album, artwork: self.localArtworkURL(for: id)
                ))
                let finalBytes = Self.fileSize(finishedURL) ?? bytes
                let filePath = SongFiles.publish(finishedURL, id: id, title: item.title, artists: item.artists)

                let song = DownloadedSong(
                    id: id,
                    title: item.title,
                    artists: item.artists,
                    album: item.album,
                    duration: item.duration,
                    thumbnailUrl: item.thumbnailUrl,
                    byteCount: finalBytes,
                    downloadedAt: Date(),
                    remuxed: remuxed,
                    tagged: remuxed,
                    filePath: filePath
                )
                self.songs.removeAll { $0.id == id }
                self.songs.insert(song, at: 0)
                self.states[id] = nil
                self.saveIndex()
                NSLog("[TuneUpDownload] done id=\(id) bytes=\(bytes) client=\(result.sourceClient) mime=\(result.mimeType)")
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: self.privateAudioURL(for: id).appendingPathExtension("part"))
                self.states[id] = nil
                NSLog("[TuneUpDownload] cancelled id=\(id)")
            } catch {
                try? FileManager.default.removeItem(at: self.privateAudioURL(for: id).appendingPathExtension("part"))
                self.states[id] = .failed(message: error.localizedDescription)
                NSLog("[TuneUpDownload] failed id=\(id): \(error.localizedDescription)")
            }
            self.tasks[id] = nil
            self.startWaitingDownloads()
        }
    }

    func cancel(_ id: String) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index)
            states[id] = nil
            return
        }
        tasks[id]?.cancel()
    }

    func delete(_ id: String) {
        cancel(id)
        if let song = songs.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: audioURL(for: song))
        }
        try? FileManager.default.removeItem(at: artworkURL(for: id))
        songs.removeAll { $0.id == id }
        states[id] = nil
        saveIndex()
    }

    // MARK: - Resolve + fetch

    private func resolveAudio(videoId: String) async throws -> PlaybackResolveResult {
        let resolver = self.resolver
        return try await withCheckedThrowingContinuation { continuation in
            resolver.resolveDownload(
                videoId: videoId,
                onSuccess: { continuation.resume(returning: $0) },
                onFailure: { continuation.resume(throwing: DownloadError.resolve($0)) },
                onLog: { NSLog("[TuneUpDownload] \($0)") }
            )
        }
    }

    /// Sequential 1 MB Range requests written straight to disk. Returns bytes written.
    nonisolated private static func fetch(
        url: URL,
        userAgent: String,
        expectedLength: Int64?,
        destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> Int64 {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var offset: Int64 = 0
        var total = expectedLength

        while total == nil || offset < total! {
            try Task.checkCancellation()
            let end = offset + chunkSize - 1
            var request = URLRequest(url: url)
            request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            if !userAgent.isEmpty {
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            }

            let (data, http) = try await fetchChunk(request)
            if total == nil, let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = contentRange.lastIndex(of: "/") {
                total = Int64(contentRange[contentRange.index(after: slash)...])
            }
            if data.isEmpty { break }
            try handle.write(contentsOf: data)
            offset += Int64(data.count)
            if let total, total > 0 {
                onProgress(min(1, Double(offset) / Double(total)))
            }
            // A 200 means the server ignored Range and sent the whole file.
            if http.statusCode == 200 { break }
        }

        if let total, offset != total {
            throw DownloadError.incomplete(expected: total, received: offset)
        }
        return offset
    }

    nonisolated private static func fetchChunk(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error = DownloadError.http(0)
        for attempt in 1...maxAttemptsPerChunk {
            try Task.checkCancellation()
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw DownloadError.http(0) }
                guard http.statusCode == 206 || http.statusCode == 200 else { throw DownloadError.http(http.statusCode) }
                return (data, http)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt < maxAttemptsPerChunk {
                    try await Task.sleep(for: .milliseconds(500 * attempt))
                }
            }
        }
        throw lastError
    }

    private func saveArtwork(from urlString: String?, id: String) async {
        guard let urlString, let url = URL(string: urlString) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard UIImage(data: data) != nil else { return }
            try data.write(to: artworkURL(for: id), options: .atomic)
        } catch {
            // Artwork is best-effort.
        }
    }

    // MARK: - Storage

    private func audioURL(for song: DownloadedSong) -> URL {
        song.filePath.map(SongFiles.url(forPath:)) ?? privateAudioURL(for: song.id)
    }

    /// Where a song is downloaded and finished before it moves to the Files folder.
    private func privateAudioURL(for id: String) -> URL {
        directory.appendingPathComponent("\(id).m4a")
    }

    private func artworkURL(for id: String) -> URL {
        directory.appendingPathComponent("\(id).jpg")
    }

    private var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([DownloadedSong].self, from: data) else { return }
        songs = decoded
        moveOlderDownloadsToFiles()
        syncWithFilesFolder()
        updateOlderDownloads()
    }

    /// Older versions kept audio in the app's private folder; move it where Files can show it.
    private func moveOlderDownloadsToFiles() {
        var moved = songs
        for index in moved.indices where moved[index].filePath == nil {
            let song = moved[index]
            let url = privateAudioURL(for: song.id)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            moved[index].filePath = SongFiles.publish(url, id: song.id, title: song.title, artists: song.artists)
        }
        guard moved != songs else { return }
        NSLog("[TuneUpDownload] moved \(zip(moved, songs).filter { $0.filePath != $1.filePath }.count) songs to the Files folder")
        songs = moved
        saveIndex()
    }

    /// Songs can be renamed, moved or deleted in the Files app: follow the first two, and drop
    /// songs whose file is gone.
    func syncWithFilesFolder() {
        func exists(_ song: DownloadedSong) -> Bool {
            FileManager.default.fileExists(atPath: audioURL(for: song).path)
        }
        guard !songs.allSatisfy(exists) else { return }
        let found = SongFiles.findAll()
        songs = songs.compactMap { song in
            if exists(song) { return song }
            guard let path = found[song.id] else {
                NSLog("[TuneUpDownload] file deleted for id=\(song.id)")
                try? FileManager.default.removeItem(at: artworkURL(for: song.id))
                return nil
            }
            var song = song
            song.filePath = path
            return song
        }
        saveIndex()
    }

    /// One-time fix-up for songs downloaded before remuxing or tagging existed.
    private func updateOlderDownloads() {
        let pending = songs.filter { $0.remuxed != true || $0.tagged != true }.map(\.id)
        guard !pending.isEmpty else { return }
        Task { [weak self] in
            for id in pending {
                guard let self else { return }
                // Don't swap the file of the song that's playing; the next launch updates it.
                guard id != SearchViewModel.shared.currentItem?.id,
                      let song = self.songs.first(where: { $0.id == id }) else { continue }
                let url = self.audioURL(for: song)
                let ok = await Self.remux(fileAt: url, tags: SongFiles.tags(
                    title: song.title, artists: song.artists, album: song.album, artwork: self.localArtworkURL(for: id)
                ))
                if ok { SongFiles.mark(url, id: id) } // It's a new file, without the old one's attributes.
                guard let index = self.songs.firstIndex(where: { $0.id == id }) else { continue }
                self.songs[index].remuxed = ok || song.remuxed == true
                self.songs[index].tagged = ok
                if let size = Self.fileSize(url) { self.songs[index].byteCount = size }
                NSLog("[TuneUpDownload] updated older download id=\(id) ok=\(ok)")
            }
            self?.saveIndex()
        }
    }

    // MARK: - Remux

    /// Rewrites a fragmented (DASH) MP4 as a regular .m4a in place, without re-encoding, and
    /// stores `tags` in it.
    /// Returns false (and leaves the original untouched) if the export fails.
    nonisolated static func remux(fileAt url: URL, tags: [AVMetadataItem]) async -> Bool {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            return false
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("remux-\(UUID().uuidString).m4a")
        export.outputURL = tempURL
        export.outputFileType = .m4a
        export.shouldOptimizeForNetworkUse = false
        export.metadata = tags

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { continuation.resume() }
        }
        guard export.status == .completed else {
            NSLog("[TuneUpDownload] remux failed: \(export.error?.localizedDescription ?? "unknown")")
            try? FileManager.default.removeItem(at: tempURL)
            return false
        }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            return true
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            return false
        }
    }

    nonisolated private static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    private func saveIndex() {
        do {
            let data = try JSONEncoder().encode(songs)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            NSLog("[TuneUpDownload] index save failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - UI

/// Trailing button on a search row: download / progress (tap to cancel) / done / retry.
struct DownloadButton: View {
    let item: SearchItem
    @ObservedObject private var manager = DownloadManager.shared

    var body: some View {
        Group {
            if manager.isDownloaded(item.id) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            } else {
                switch manager.states[item.id] {
                case .downloading(let progress):
                    Button {
                        manager.cancel(item.id)
                    } label: {
                        ZStack {
                            Circle().stroke(.quaternary, lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: max(0.02, progress))
                                .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: "stop.fill").font(.system(size: 8))
                        }
                        .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel("Cancel download")
                case .failed:
                    Button {
                        manager.download(item)
                    } label: {
                        Image(systemName: "exclamationmark.arrow.circlepath")
                            .foregroundStyle(.orange)
                    }
                    .accessibilityLabel("Retry download")
                case nil:
                    Button {
                        manager.download(item)
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    .accessibilityLabel("Download")
                }
            }
        }
        .font(.title3)
        .buttonStyle(.borderless)
        .frame(width: 32, height: 32)
    }
}

/// Offline library: downloaded songs, tap to play, swipe to delete.
struct DownloadsListView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var manager = DownloadManager.shared

    var body: some View {
        if manager.songs.isEmpty {
            ContentUnavailableView(
                "No Downloads",
                systemImage: "arrow.down.circle",
                description: Text("Tap the download button next to a song to save it for offline listening.")
            )
        } else {
            List {
                Section {
                    ForEach(manager.songs) { song in
                        Button {
                            viewModel.play(song.searchItem, from: manager.songs.map(\.searchItem))
                        } label: {
                            HStack(spacing: 12) {
                                DownloadedArtwork(song: song)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(song.title)
                                        .font(.headline)
                                        .foregroundStyle(isCurrent(song) ? Color.accentColor : Color.primary)
                                        .lineLimit(2)
                                    if !song.subtitle.isEmpty {
                                        Text(song.subtitle)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 8)
                                if isCurrent(song) {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .foregroundStyle(Color.accentColor)
                                        .accessibilityLabel("Now playing")
                                }
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .songContextMenu(song.searchItem, viewModel: viewModel)
                    }
                    .onDelete { offsets in
                        for id in offsets.map({ manager.songs[$0].id }) {
                            manager.delete(id)
                        }
                    }
                } footer: {
                    Text("\(manager.songs.count == 1 ? "1 song" : "\(manager.songs.count) songs") • \(ByteCountFormatter.string(fromByteCount: manager.totalBytes, countStyle: .file))")
                }
            }
            .listStyle(.plain)
        }
    }
}

private extension DownloadsListView {
    func isCurrent(_ song: DownloadedSong) -> Bool {
        viewModel.selectedPlaybackItem?.id == song.id
    }
}

private struct DownloadedArtwork: View {
    let song: DownloadedSong

    var body: some View {
        Group {
            if let url = DownloadManager.shared.localArtworkURL(for: song.id),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
