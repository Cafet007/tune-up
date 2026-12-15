import Combine
import Foundation
import Shared
import UIKit
import WidgetKit

/// Keeps the Now Playing widget in sync with the player, and runs the widget's
/// Play/Pause, Next and Previous buttons against the app's one player.
@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()

    private var cancellables: Set<AnyCancellable> = []
    private var started = false
    private var lastWritten: NowPlayingSnapshot?
    private var artworkSongID: String?
    private var pendingWrite: Task<Void, Never>?

    private var viewModel: SearchViewModel { .shared }

    func start() {
        guard !started else { return }
        started = true

        PlaybackCommandCenter.handler = { [weak self] command in
            guard let self else { return }
            switch command {
            case .togglePlayPause: self.viewModel.togglePlayback()
            case .next: self.viewModel.playNext()
            case .previous: self.viewModel.playPrevious()
            }
            self.scheduleWrite()
        }

        let vm = viewModel
        Publishers.MergeMany(
            vm.$selectedPlaybackItem.map { _ in () }.eraseToAnyPublisher(),
            vm.$isPlaying.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
            vm.$queueIndex.map { _ in () }.eraseToAnyPublisher(),
            vm.$queue.map { _ in () }.eraseToAnyPublisher(),
            vm.clock.$duration.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        )
        .sink { [weak self] in self?.scheduleWrite() }
        .store(in: &cancellables)

        // Position ticks twice a second; only a jump (seek, restart) needs a new snapshot,
        // since the widget animates normal progress by itself.
        vm.clock.$elapsed
            .sink { [weak self] elapsed in self?.checkForJump(elapsed) }
            .store(in: &cancellables)

        scheduleWrite()
    }

    private func checkForJump(_ elapsed: Double) {
        guard let last = lastWritten, last.isPlaying else { return }
        let expected = Date().timeIntervalSince(last.startDate)
        if abs(expected - elapsed) > 3 { scheduleWrite() }
    }

    /// Coalesces bursts of changes (a song change touches several properties at once).
    private func scheduleWrite() {
        pendingWrite?.cancel()
        pendingWrite = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.write()
        }
    }

    private func write() {
        let vm = viewModel
        guard let item = vm.selectedPlaybackItem else {
            if lastWritten != nil {
                lastWritten = nil
                NowPlayingSnapshot.save(nil)
                reload()
            }
            return
        }
        let duration = vm.durationSeconds > 0
            ? vm.durationSeconds
            : (SearchViewModel.parseDurationSeconds(item.duration) ?? 0)
        let snapshot = NowPlayingSnapshot(
            songID: item.id,
            title: item.title,
            artist: item.artists,
            isPlaying: vm.isPlaying,
            elapsed: max(0, min(vm.elapsedSeconds, duration > 0 ? duration : .greatestFiniteMagnitude)),
            duration: duration,
            capturedAt: Date(),
            hasNext: vm.hasNext || (vm.repeatMode == .all && !vm.queue.isEmpty),
            hasPrevious: true,
            isDownloaded: DownloadManager.shared.isDownloaded(item.id)
        )
        // Skip identical writes: same song and state, and the position is where the last
        // snapshot already puts it (by its timer when playing, or exactly when paused).
        if let last = lastWritten, last.songID == snapshot.songID, last.isPlaying == snapshot.isPlaying,
           last.duration == snapshot.duration, last.hasNext == snapshot.hasNext {
            let samePosition = snapshot.isPlaying
                ? abs(last.startDate.timeIntervalSince(snapshot.startDate)) < 2
                : abs(last.elapsed - snapshot.elapsed) < 2
            if samePosition { return }
        }
        lastWritten = snapshot
        NowPlayingSnapshot.save(snapshot)
        if artworkSongID != item.id {
            artworkSongID = item.id
            saveArtwork(for: item)
        }
        reload()
    }

    private func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: TuneUpShared.nowPlayingWidgetKind)
        if #available(iOS 18.0, *) {
            // Next and Previous always look the same; only Play / Pause changes.
            ControlCenter.shared.reloadControls(ofKind: TuneUpShared.playPauseControlKind)
        }
    }

    /// A small JPEG in the shared container (widgets can't fetch from the network quickly).
    private func saveArtwork(for item: SearchItem) {
        guard let destination = NowPlayingSnapshot.artworkURL else { return }
        let songID = item.id
        let localURL = DownloadManager.shared.localArtworkURL(for: songID)
        let remoteURL = item.thumbnailUrl.flatMap(URL.init(string:))
        Task.detached(priority: .utility) {
            var data: Data?
            if let localURL { data = try? Data(contentsOf: localURL) }
            if data == nil, let remoteURL { data = try? await URLSession.shared.data(from: remoteURL).0 }
            guard let data, let image = UIImage(data: data) else {
                try? FileManager.default.removeItem(at: destination)
                return
            }
            let jpeg = Self.squareThumbnail(image, side: 360)?.jpegData(compressionQuality: 0.85)
            await MainActor.run { [weak self] in
                // A newer song may have started while this one downloaded.
                guard let self, self.artworkSongID == songID, let jpeg else { return }
                try? jpeg.write(to: destination, options: .atomic)
                self.reload()
            }
        }
    }

    /// Center-crops to a square (YouTube thumbnails are 16:9) and scales down.
    nonisolated static func squareThumbnail(_ image: UIImage, side: CGFloat) -> UIImage? {
        let size = image.size
        let edge = min(size.width, size.height)
        guard edge > 0 else { return nil }
        let crop = CGRect(x: (size.width - edge) / 2, y: (size.height - edge) / 2, width: edge, height: edge)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let scale = side / edge
            image.draw(in: CGRect(x: -crop.minX * scale, y: -crop.minY * scale,
                                  width: size.width * scale, height: size.height * scale))
        }
    }
}
