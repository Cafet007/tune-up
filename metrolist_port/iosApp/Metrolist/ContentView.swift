import AVFoundation
import SwiftUI
import Shared

struct ContentView: View {
    @StateObject private var viewModel = SearchViewModel()

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.items.isEmpty {
                    ProgressView()
                } else if let message = viewModel.errorMessage {
                    ContentUnavailableView(viewModel.errorTitle, systemImage: viewModel.errorIcon, description: Text(message))
                } else if viewModel.items.isEmpty && viewModel.hasSearched {
                    ContentUnavailableView("No Results", systemImage: "magnifyingglass", description: Text("Try a different song or artist."))
                } else if viewModel.items.isEmpty {
                    ContentUnavailableView("Search Songs", systemImage: "music.note.list")
                } else {
                    List(viewModel.items, id: \.id) { item in
                        Button {
                            viewModel.resolvePlayback(for: item)
                        } label: {
                            SearchResultRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Metrolist")
            .searchable(text: $viewModel.query, prompt: "Search songs")
            .onSubmit(of: .search) {
                viewModel.search()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.search()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .disabled(viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isLoading)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if viewModel.isLoading && !viewModel.items.isEmpty {
                        ProgressView()
                            .padding(12)
                            .background(.regularMaterial, in: Capsule())
                    }

                    if let item = viewModel.selectedPlaybackItem, viewModel.playbackResult != nil {
                        MiniPlayerView(
                            item: item,
                            isPlaying: viewModel.isPlaying,
                            onOpen: {
                                viewModel.isPlaybackSheetPresented = true
                            },
                            onTogglePlayback: {
                                viewModel.togglePlayback()
                            },
                            onStop: {
                                viewModel.stopPlayback()
                            }
                        )
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom, 12)
            }
            .sheet(isPresented: $viewModel.isPlaybackSheetPresented) {
                PlaybackResolveSheet(
                    item: viewModel.selectedPlaybackItem,
                    result: viewModel.playbackResult,
                    errorMessage: viewModel.playbackErrorMessage,
                    playerErrorMessage: viewModel.playerErrorMessage,
                    playerStatusText: viewModel.playerStatusText,
                    playbackElapsedText: viewModel.playbackElapsedText,
                    isResolving: viewModel.isResolvingPlayback,
                    isPlaying: viewModel.isPlaying,
                    onTogglePlayback: {
                        viewModel.togglePlayback()
                    },
                    onStop: {
                        viewModel.stopPlayback()
                    },
                    onPlayTestTone: {
                        viewModel.playTestTone()
                    }
                )
                .presentationDetents([.medium, .large])
            }
        }
    }
}

private struct SearchResultRow: View {
    let item: SearchItem

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(urlString: item.thumbnailUrl)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
    }
}

private struct ArtworkView: View {
    let urlString: String?
    var size: CGFloat = 56

    var body: some View {
        AsyncImage(url: urlString.flatMap(URL.init(string:))) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            ZStack {
                Rectangle()
                    .fill(.quaternary)
                Image(systemName: "music.note")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct PlaybackResolveSheet: View {
    let item: SearchItem?
    let result: PlaybackResolveResult?
    let errorMessage: String?
    let playerErrorMessage: String?
    let playerStatusText: String?
    let playbackElapsedText: String
    let isResolving: Bool
    let isPlaying: Bool
    let onTogglePlayback: () -> Void
    let onStop: () -> Void
    let onPlayTestTone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if let item {
                    Section {
                        SearchResultRow(item: item)
                    }
                }

                Section {
                    if isResolving {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Resolving stream")
                        }
                    } else if let result {
                        Label(isPlaying ? "Playing" : "Stream resolved", systemImage: isPlaying ? "speaker.wave.2" : "checkmark.circle")
                            .foregroundStyle(isPlaying ? .blue : .green)

                        HStack(spacing: 12) {
                            Button {
                                onTogglePlayback()
                            } label: {
                                Label(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill")
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                onStop()
                            } label: {
                                Label("Stop", systemImage: "stop.fill")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)

                        Button {
                            onPlayTestTone()
                        } label: {
                            Label("Test Tone", systemImage: "waveform")
                        }
                        .buttonStyle(.bordered)

                        if let playerErrorMessage {
                            Label("Audio failed", systemImage: "speaker.slash")
                                .foregroundStyle(.red)

                            Text(playerErrorMessage)
                                .foregroundStyle(.secondary)
                        }

                        PlaybackInfoRow(label: "Format", value: result.mimeType)
                        PlaybackInfoRow(label: "Bitrate", value: result.bitrateText)
                        PlaybackInfoRow(label: "Client", value: result.sourceClient)
                        PlaybackInfoRow(label: "Player", value: playerStatusText ?? "Starting")
                        PlaybackInfoRow(label: "Elapsed", value: playbackElapsedText)

                        if let duration = result.durationText {
                            PlaybackInfoRow(label: "Duration", value: duration)
                        }

                        if let expiry = result.expiresInSecondsText {
                            PlaybackInfoRow(label: "Expires", value: "\(expiry)s")
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Stream URL")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(result.streamUrl)
                                .font(.caption2)
                                .textSelection(.enabled)
                                .lineLimit(4)
                        }
                        .padding(.vertical, 4)
                    } else if let errorMessage {
                        Label("Playback blocked", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)

                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Playback")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct MiniPlayerView: View {
    let item: SearchItem
    let isPlaying: Bool
    let onOpen: () -> Void
    let onTogglePlayback: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                onOpen()
            } label: {
                HStack(spacing: 10) {
                    ArtworkView(urlString: item.thumbnailUrl, size: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(isPlaying ? "Playing" : "Paused")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button {
                onTogglePlayback()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderedProminent)

            Button {
                onStop()
            } label: {
                Image(systemName: "stop.fill")
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(radius: 8, y: 4)
    }
}

private struct PlaybackInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
        }
    }
}

@MainActor
private final class SearchViewModel: ObservableObject {
    @Published var query: String = ""
    @Published var items: [SearchItem] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var hasSearched: Bool = false
    @Published var selectedPlaybackItem: SearchItem?
    @Published var playbackResult: PlaybackResolveResult?
    @Published var playbackErrorMessage: String?
    @Published var playerErrorMessage: String?
    @Published var playerStatusText: String?
    @Published var playbackElapsedText: String = "0:00"
    @Published var isResolvingPlayback: Bool = false
    @Published var isPlaybackSheetPresented: Bool = false
    @Published var isPlaying: Bool = false

    private let searchService = SearchService()
    private let playbackService = PlaybackResolverService()
    private var player: AVPlayer?
    private var testTonePlayer: AVAudioPlayer?
    private var playbackEndObserver: NSObjectProtocol?
    private var playbackFailureObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlStatusObservation: NSKeyValueObservation?
    private var periodicTimeObserver: Any?

    func search() {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            items = []
            errorMessage = nil
            hasSearched = false
            return
        }

        isLoading = true
        errorMessage = nil
        hasSearched = true

        searchService.search(
            query: trimmedQuery,
            onSuccess: { [weak self] result in
                Task { @MainActor in
                    self?.items = result.items
                    self?.isLoading = false
                }
            },
            onFailure: { [weak self] message in
                Task { @MainActor in
                    self?.errorMessage = message
                    self?.isLoading = false
                }
            }
        )
    }

    func resolvePlayback(for item: SearchItem) {
        selectedPlaybackItem = item
        playbackResult = nil
        playbackErrorMessage = nil
        playerErrorMessage = nil
        playerStatusText = nil
        playbackElapsedText = "0:00"
        isResolvingPlayback = true
        isPlaybackSheetPresented = true
        clearPlayer(deactivateSession: false)

        playbackService.resolve(
            videoId: item.id,
            onSuccess: { [weak self] result in
                Task { @MainActor in
                    self?.playbackResult = result
                    self?.isResolvingPlayback = false
                    self?.startPlayback(with: result)
                }
            },
            onFailure: { [weak self] message in
                Task { @MainActor in
                    self?.playbackErrorMessage = message
                    self?.isResolvingPlayback = false
                }
            }
        )
    }

    func togglePlayback() {
        guard let player else {
            if let playbackResult {
                startPlayback(with: playbackResult)
            }
            return
        }

        if isPlaying {
            player.pause()
            isPlaying = false
            playerStatusText = "Paused"
        } else {
            player.play()
            playerErrorMessage = nil
            isPlaying = true
            playerStatusText = "Play requested"
        }
    }

    func stopPlayback() {
        clearPlayer(deactivateSession: true)
    }

    func playTestTone() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let url = try makeTestToneFile()
            let audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer.volume = 1
            audioPlayer.prepareToPlay()
            testTonePlayer = audioPlayer
            audioPlayer.play()
            playerStatusText = "Local test tone playing"
        } catch {
            playerErrorMessage = "Test tone failed: \(error.localizedDescription)"
        }
    }

    private func startPlayback(with result: PlaybackResolveResult) {
        clearPlayer(deactivateSession: false)
        playerErrorMessage = nil
        playerStatusText = "Preparing stream"
        playbackElapsedText = "0:00"

        guard let url = URL(string: result.streamUrl) else {
            playerErrorMessage = "Invalid stream URL"
            playerStatusText = "Invalid URL"
            return
        }

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            playerErrorMessage = "Audio setup failed: \(error.localizedDescription)"
            playerStatusText = "Audio setup failed"
            return
        }

        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 3
        playbackEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.player?.seek(to: .zero)
                self?.playerStatusText = "Ended"
            }
        }
        playbackFailureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                self?.playerErrorMessage = error?.localizedDescription ?? "Audio playback failed"
                self?.playerStatusText = "Failed"
                self?.isPlaying = false
            }
        }

        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = true
        player.volume = 1
        player.isMuted = false
        observePlayer(player, item: item)
        self.player = player
        player.play()
        isPlaying = true
        playerStatusText = "Play requested"
    }

    private func clearPlayer(deactivateSession: Bool) {
        itemStatusObservation = nil
        timeControlStatusObservation = nil

        if let playbackEndObserver {
            NotificationCenter.default.removeObserver(playbackEndObserver)
            self.playbackEndObserver = nil
        }

        if let playbackFailureObserver {
            NotificationCenter.default.removeObserver(playbackFailureObserver)
            self.playbackFailureObserver = nil
        }

        if let periodicTimeObserver {
            player?.removeTimeObserver(periodicTimeObserver)
            self.periodicTimeObserver = nil
        }

        player?.pause()
        player = nil
        isPlaying = false
        playbackElapsedText = "0:00"

        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func observePlayer(_ player: AVPlayer, item: AVPlayerItem) {
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                switch item.status {
                case .unknown:
                    self?.playerStatusText = "Loading stream"
                case .readyToPlay:
                    self?.playerStatusText = "Stream ready"
                case .failed:
                    self?.playerStatusText = "Stream failed"
                    self?.playerErrorMessage = item.error?.localizedDescription ?? "AVPlayerItem failed"
                    self?.isPlaying = false
                @unknown default:
                    self?.playerStatusText = "Unknown stream status"
                }
            }
        }

        timeControlStatusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                switch player.timeControlStatus {
                case .paused:
                    self?.isPlaying = false
                    self?.playerStatusText = "Paused"
                case .waitingToPlayAtSpecifiedRate:
                    self?.isPlaying = false
                    let reason = player.reasonForWaitingToPlay?.rawValue ?? "buffering"
                    self?.playerStatusText = "Waiting: \(reason)"
                case .playing:
                    self?.isPlaying = true
                    self?.playerStatusText = "Playing audio"
                @unknown default:
                    self?.playerStatusText = "Unknown player status"
                }
            }
        }

        periodicTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                self?.playbackElapsedText = Self.formatPlaybackTime(time.seconds)
            }
        }
    }

    private func makeTestToneFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("metrolist-test-tone.wav")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        let sampleRate = 44_100.0
        let duration = 1.25
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount

        let samples = buffer.floatChannelData![0]
        for frame in 0..<Int(frameCount) {
            let time = Double(frame) / sampleRate
            let envelope = min(1, min(time / 0.04, (duration - time) / 0.12))
            samples[frame] = Float(sin(2 * Double.pi * 880 * time) * 0.25 * envelope)
        }

        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    private static func formatPlaybackTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else {
            return "0:00"
        }

        let totalSeconds = Int(seconds.rounded(.down))
        return "\(totalSeconds / 60):\(String(format: "%02d", totalSeconds % 60))"
    }

    deinit {
        searchService.close()
        playbackService.close()
    }

    var errorTitle: String {
        guard let errorMessage else {
            return "Search Failed"
        }

        if errorMessage.localizedCaseInsensitiveContains("VPN") ||
            errorMessage.localizedCaseInsensitiveContains("region") {
            return "YouTube Music Unavailable"
        }

        return "Search Failed"
    }

    var errorIcon: String {
        errorTitle == "YouTube Music Unavailable" ? "network.slash" : "exclamationmark.triangle"
    }
}

#Preview {
    ContentView()
}
