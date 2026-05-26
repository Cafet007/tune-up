import AVFoundation
import MediaPlayer
import SwiftUI
import Shared
import UIKit
import UniformTypeIdentifiers
import WebKit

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
            .background(alignment: .topLeading) {
                // YouTube iframe WebView. MUST be within the visible viewport (not
                // offscreen) for WebKit to register it as an "active" media player —
                // otherwise audio is suspended the instant the app backgrounds.
                // We keep it at ~50×30 with very low opacity so the user can't see it
                // but WebKit treats it as a real video element.
                YouTubeIframePlayerView(player: viewModel.iframePlayer)
                    .frame(width: 80, height: 60)
                    .opacity(0.001)
                    .allowsHitTesting(false)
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
                    streamDebugText: viewModel.streamDebugText,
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
    let streamDebugText: String?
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

                        if let streamDebugText {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Stream debug")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(streamDebugText)
                                    .font(.caption2)
                                    .textSelection(.enabled)
                                    .lineLimit(20)
                            }
                            .padding(.vertical, 4)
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
    @Published var streamDebugText: String?

    let iframePlayer = YouTubeIframePlayer()
    private let searchService = SearchService()
    private let playbackService = PlaybackResolverService()
    private let poTokenService = YouTubePoTokenService()
    private var player: AVPlayer?
    private var testTonePlayer: AVAudioPlayer?
    private var playbackStartGeneration = 0
    private var playbackEndObserver: NSObjectProtocol?
    private var playbackFailureObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlStatusObservation: NSKeyValueObservation?
    private var bufferEmptyObservation: NSKeyValueObservation?
    private var likelyToKeepUpObservation: NSKeyValueObservation?
    private var periodicTimeObserver: Any?
    private var streamLoader: StreamResourceLoader?
    private var remoteCommandsRegistered = false
    private var nowPlayingArtworkURLString: String?
    private var streamingDataPoToken: String?
    private var iframeBound = false
    private var iframeTickTask: Task<Void, Never>?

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

    private static let webRemixSignatureTimestamp: Int32 = 20543

    /// Bridges YouTubeIframePlayer's @Published state into our view-model's existing
    /// isPlaying / playerStatusText / playbackElapsedText so the rest of the UI keeps working.
    func bindIframePlayer() {
        guard !iframeBound else { return }
        iframeBound = true
        iframePlayer.onStateChange = { [weak self] state in
            guard let self else { return }
            switch state {
            case .playing:
                self.isPlaying = true
                self.playerStatusText = "Playing audio"
                self.playerErrorMessage = nil
            case .paused:
                self.isPlaying = false
                self.playerStatusText = "Paused"
            case .buffering:
                self.isPlaying = false
                self.playerStatusText = "Buffering"
            case .ended:
                self.isPlaying = false
                self.playerStatusText = "Ended"
            case .unstarted, .cued:
                break
            }
            self.updateNowPlayingPlaybackState()
        }
        // Mirror elapsed time + duration from iframe ticks into our UI strings.
        iframeTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                self.playbackElapsedText = Self.formatPlaybackTime(self.iframePlayer.currentTime)
                self.updateNowPlayingPlaybackState()
            }
        }
    }

    func playUsingIframe(item: SearchItem) {
        bindIframePlayer()
        selectedPlaybackItem = item
        playbackResult = nil
        playbackErrorMessage = nil
        playerErrorMessage = nil
        playerStatusText = "Loading"
        playbackElapsedText = "0:00"
        streamDebugText = nil
        isResolvingPlayback = false
        isPlaybackSheetPresented = true
        // Audio session needs to be active before WebView starts playing.
        _ = activateAudioSession()
        registerRemoteCommandsIfNeeded()
        // Build a lightweight result object so the existing UI still has metadata.
        let synthetic = PlaybackResolveResult(
            videoId: item.id,
            title: item.title,
            author: item.subtitle.isEmpty ? nil : item.subtitle,
            durationText: item.duration,
            streamUrl: "youtube-iframe://\(item.id)",
            signatureCipher: nil,
            mimeType: "youtube/iframe",
            bitrateText: "—",
            contentLengthText: nil,
            expiresInSecondsText: nil,
            audioQuality: nil,
            sourceClient: "YouTube iframe",
            streamUserAgent: "",
            requiresStreamPoToken: false,
            requiresNTransform: false
        )
        playbackResult = synthetic
        updateNowPlayingMetadata(item: item, result: synthetic)
        iframePlayer.loadVideo(videoId: item.id, autoplay: true)
        NSLog("[MetrolistIframe] loadVideo id=\(item.id)")
    }

    func resolvePlayback(for item: SearchItem) {
        // Kept for backwards compatibility; route everything through the iframe player.
        playUsingIframe(item: item)
    }

    func resolvePlaybackLegacy(for item: SearchItem) {
        NSLog("[MetrolistStream] resolvePlayback id=\(item.id) title=\(item.title)")
        selectedPlaybackItem = item
        playbackResult = nil
        playbackErrorMessage = nil
        playerErrorMessage = nil
        playerStatusText = nil
        playbackElapsedText = "0:00"
        isResolvingPlayback = true
        isPlaybackSheetPresented = true
        clearPlayer(deactivateSession: false)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let tokens: YouTubePoTokenService.WebPoTokenSet?
            do {
                tokens = try await self.poTokenService.webPoTokens(videoId: item.id)
                NSLog("[MetrolistStream] minted web tokens visitor=\(tokens?.visitorData.prefix(12) ?? "?")")
            } catch {
                NSLog("[MetrolistStream] PoToken mint failed: \(error.localizedDescription) — falling back to non-WEB clients")
                tokens = nil
            }
            self.streamingDataPoToken = tokens?.streamingDataPoToken

            let sigTimestamp = Self.webRemixSignatureTimestamp

            self.playbackService.resolve(
                videoId: item.id,
                onSuccess: { [weak self] result in
                    NSLog("[MetrolistStream] resolved client=\(result.sourceClient) mime=\(result.mimeType) bitrate=\(result.bitrateText) cipher=\(result.signatureCipher != nil) needsN=\(result.requiresNTransform)")
                    Task { @MainActor in
                        guard let self else { return }
                        do {
                            let prepared = try await self.prepareStreamUrl(result: result)
                            self.playbackResult = prepared
                            self.isResolvingPlayback = false
                            self.startPlayback(with: prepared)
                        } catch {
                            NSLog("[MetrolistStream] cipher pipeline failed: \(error.localizedDescription)")
                            self.playbackErrorMessage = "Stream prep failed: \(error.localizedDescription)"
                            self.isResolvingPlayback = false
                        }
                    }
                },
                onFailure: { [weak self] message in
                    NSLog("[MetrolistStream] resolve failed: \(message)")
                    Task { @MainActor in
                        self?.playbackErrorMessage = message
                        self?.isResolvingPlayback = false
                    }
                },
                onLog: { line in
                    NSLog("[MetrolistStream] \(line)")
                },
                visitorData: tokens?.visitorData,
                playerRequestPoToken: tokens?.playerRequestPoToken,
                signatureTimestamp: sigTimestamp
            )
        }
    }

    /// Run the cipher pipeline on a freshly-resolved result: deobfuscate signatureCipher
    /// if present, n-transform the URL, and append the streaming PoToken. Returns a new
    /// PlaybackResolveResult whose `streamUrl` is fully playable.
    private func prepareStreamUrl(result: PlaybackResolveResult) async throws -> PlaybackResolveResult {
        var url = result.streamUrl

        if result.signatureCipher != nil || result.requiresNTransform {
            let bundle: PlayerJsBundle
            do {
                bundle = try await CipherService.shared.obtainBundle()
            } catch {
                NSLog("[MetrolistCipher] obtain bundle failed: \(error.localizedDescription)")
                throw error
            }

            if let cipher = result.signatureCipher {
                if bundle.canDescramble {
                    url = try bundle.deobfuscateSignatureCipher(cipher)
                    NSLog("[MetrolistCipher] signature deobfuscated")
                } else {
                    throw CipherError.sigFunctionNotFound
                }
            }

            if result.requiresNTransform || url.contains("&n=") || url.contains("?n=") {
                if bundle.canDescramble {
                    url = try bundle.transformN(in: url)
                    NSLog("[MetrolistCipher] n-transform applied")
                } else {
                    NSLog("[MetrolistCipher] n-transform skipped (no runner) — throttle may kick in")
                }
            }
        }

        if result.requiresStreamPoToken, let pot = streamingDataPoToken, !url.contains("&pot=") && !url.contains("?pot=") {
            let separator = url.contains("?") ? "&" : "?"
            let escaped = pot.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pot
            url = "\(url)\(separator)pot=\(escaped)"
            NSLog("[MetrolistCipher] appended streamingDataPoToken")
        }

        return PlaybackResolveResult(
            videoId: result.videoId,
            title: result.title,
            author: result.author,
            durationText: result.durationText,
            streamUrl: url,
            signatureCipher: result.signatureCipher,
            mimeType: result.mimeType,
            bitrateText: result.bitrateText,
            contentLengthText: result.contentLengthText,
            expiresInSecondsText: result.expiresInSecondsText,
            audioQuality: result.audioQuality,
            sourceClient: result.sourceClient,
            streamUserAgent: result.streamUserAgent,
            requiresStreamPoToken: result.requiresStreamPoToken,
            requiresNTransform: result.requiresNTransform
        )
    }

    func togglePlayback() {
        if iframePlayer.isPlaying {
            iframePlayer.pause()
        } else {
            iframePlayer.play()
        }
    }

    func stopPlayback() {
        iframePlayer.stop()
        isPlaying = false
        playerStatusText = "Stopped"
        playbackElapsedText = "0:00"
        clearNowPlayingInfo()
    }

    func playTestTone() {
        if let error = activateAudioSession() {
            playerErrorMessage = "Test tone failed: \(error.localizedDescription)"
            return
        }
        do {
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
        playbackStartGeneration += 1
        let generation = playbackStartGeneration
        playerErrorMessage = nil
        playerStatusText = "Preparing stream"
        playbackElapsedText = "0:00"
        streamDebugText = nil

        guard let url = URL(string: result.streamUrl) else {
            playerErrorMessage = "Invalid stream URL"
            playerStatusText = "Invalid URL"
            return
        }

        if let setupError = activateAudioSession() {
            playerErrorMessage = "Audio setup failed: \(setupError.localizedDescription)"
            playerStatusText = "Audio setup failed"
            return
        }

        registerRemoteCommandsIfNeeded()
        if let item = selectedPlaybackItem {
            updateNowPlayingMetadata(item: item, result: result)
        }

        Task { [weak self] in
            await self?.startResolvedPlayback(result: result, url: url, generation: generation)
        }
    }

    nonisolated private func refetchStreamURL(videoId: String) async -> URL? {
        let (service, poService) = await MainActor.run { (self.playbackService, self.poTokenService) }
        let mintedTokens: YouTubePoTokenService.WebPoTokenSet?
        do {
            mintedTokens = try await poService.webPoTokens(videoId: videoId)
        } catch {
            NSLog("[MetrolistStream] refetch mint failed: \(error.localizedDescription)")
            mintedTokens = nil
        }
        if let pot = mintedTokens?.streamingDataPoToken {
            await MainActor.run { self.streamingDataPoToken = pot }
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            service.resolve(
                videoId: videoId,
                onSuccess: { result in
                    NSLog("[MetrolistStream] refetch ✓ client=\(result.sourceClient)")
                    continuation.resume(returning: URL(string: result.streamUrl))
                },
                onFailure: { message in
                    NSLog("[MetrolistStream] refetch ✗ \(message)")
                    continuation.resume(returning: nil)
                },
                onLog: { _ in },
                visitorData: mintedTokens?.visitorData,
                playerRequestPoToken: mintedTokens?.playerRequestPoToken,
                signatureTimestamp: SearchViewModel.webRemixSignatureTimestamp
            )
        }
    }

    private func activateAudioSession() -> Error? {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
            return nil
        } catch {
            return error
        }
    }

    private func registerRemoteCommandsIfNeeded() {
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.resumeFromRemote() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.pauseFromRemote() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.togglePlayback() }
            return .success
        }
        center.stopCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.stopPlayback() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self,
                  let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self.seek(to: event.positionTime) }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.skip(by: 15) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.skip(by: -15) }
            return .success
        }
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
    }

    private func resumeFromRemote() {
        iframePlayer.play()
    }

    private func pauseFromRemote() {
        iframePlayer.pause()
    }

    private func seek(to seconds: Double) {
        iframePlayer.seek(to: max(0, seconds))
        updateNowPlayingPlaybackState()
    }

    private func skip(by deltaSeconds: Double) {
        let target = iframePlayer.currentTime + deltaSeconds
        seek(to: target)
    }

    private func updateNowPlayingMetadata(item: SearchItem, result: PlaybackResolveResult) {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = item.title
        if !item.subtitle.isEmpty {
            info[MPMediaItemPropertyArtist] = item.subtitle
            info[MPMediaItemPropertyAlbumTitle] = item.subtitle
        }
        if let durationSeconds = Self.parseDurationSeconds(result.durationText) {
            info[MPMediaItemPropertyPlaybackDuration] = durationSeconds
        }
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        info[MPNowPlayingInfoPropertyIsLiveStream] = false
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = 0.0
        info[MPNowPlayingInfoPropertyPlaybackRate] = 0.0
        if let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork],
           nowPlayingArtworkURLString == item.thumbnailUrl {
            info[MPMediaItemPropertyArtwork] = existing
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if let urlString = item.thumbnailUrl, urlString != nowPlayingArtworkURLString {
            nowPlayingArtworkURLString = urlString
            loadNowPlayingArtwork(from: urlString)
        }
    }

    private func loadNowPlayingArtwork(from urlString: String) {
        guard let url = URL(string: urlString) else { return }
        Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let image = UIImage(data: data) else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                await MainActor.run {
                    guard let self, self.nowPlayingArtworkURLString == urlString else { return }
                    var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                    info[MPMediaItemPropertyArtwork] = artwork
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
                }
            } catch {
                // Artwork is best-effort; ignore errors.
            }
        }
    }

    private func updateNowPlayingPlaybackState() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        let elapsed = iframePlayer.currentTime
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed.isFinite ? elapsed : 0
        if iframePlayer.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = iframePlayer.duration
        }
        info[MPNowPlayingInfoPropertyPlaybackRate] = iframePlayer.isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func clearNowPlayingInfo() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        nowPlayingArtworkURLString = nil
    }

    private static func parseDurationSeconds(_ text: String?) -> Double? {
        guard let text else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        var total = 0
        for part in parts {
            total = total * 60 + part
        }
        return Double(total)
    }

    private func startResolvedPlayback(result: PlaybackResolveResult, url: URL, generation: Int) async {
        var playableURL = url

        if shouldAttachPoToken(to: url, result: result) {
            if let cached = streamingDataPoToken {
                playableURL = appendingQueryItem(name: "pot", value: cached, to: url)
                NSLog("[MetrolistStream] appended cached streamingDataPoToken")
            } else {
                playerStatusText = "Preparing stream token"
                do {
                    let poToken = try await poTokenService.streamingPoToken(videoId: result.videoId)
                    guard generation == playbackStartGeneration else {
                        return
                    }
                    playableURL = appendingQueryItem(name: "pot", value: poToken, to: url)
                } catch {
                    guard generation == playbackStartGeneration else {
                        return
                    }
                    playerStatusText = "Token failed"
                    playerErrorMessage = "Could not prepare stream token: \(error.localizedDescription)"
                    return
                }
            }
        }

        guard generation == playbackStartGeneration else {
            return
        }

        if let preflightError = await preflightStream(url: playableURL, result: result, generation: generation) {
            guard generation == playbackStartGeneration else {
                return
            }
            playerStatusText = "Stream rejected"
            playerErrorMessage = preflightError
            return
        }

        guard generation == playbackStartGeneration else {
            return
        }

        let asset = makeStreamAsset(result: result, url: playableURL)
        let item = AVPlayerItem(asset: asset)
        configureAndPlay(item)
    }

    private func shouldAttachPoToken(to url: URL, result: PlaybackResolveResult) -> Bool {
        guard result.requiresStreamPoToken else {
            return false
        }

        guard let host = url.host(percentEncoded: false),
              host == "googlevideo.com" || host.hasSuffix(".googlevideo.com") else {
            return false
        }

        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .contains { $0.name == "pot" } != true
    }

    private func preflightStream(url: URL, result: PlaybackResolveResult, generation: Int) async -> String? {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        for (key, value) in makeStreamHeaders(result: result) {
            request.setValue(value, forHTTPHeaderField: key)
        }

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard generation == playbackStartGeneration else {
                return nil
            }
            guard let httpResponse = response as? HTTPURLResponse else {
                return nil
            }
            if (200...299).contains(httpResponse.statusCode) {
                return nil
            }
            let mime = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "no content-type"
            return "Stream HTTP \(httpResponse.statusCode) (\(mime))"
        } catch {
            guard generation == playbackStartGeneration else {
                return nil
            }
            return "Stream request failed: \(error.localizedDescription)"
        }
    }

    private func appendingQueryItem(name: String, value: String, to url: URL) -> URL {
        let separator = url.absoluteString.contains("?") ? "&" : "?"
        let escapedValue = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
        return URL(string: "\(url.absoluteString)\(separator)\(name)=\(escapedValue)") ?? url
    }

    private func makeStreamAsset(result: PlaybackResolveResult, url: URL) -> AVURLAsset {
        let headers = makeStreamHeaders(result: result)

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let originalScheme = components.scheme else {
            return AVURLAsset(url: url)
        }
        components.scheme = StreamResourceLoader.customScheme
        guard let proxiedURL = components.url else {
            return AVURLAsset(url: url)
        }

        let asset = AVURLAsset(url: proxiedURL)
        let videoId = result.videoId
        let loader = StreamResourceLoader(
            originalScheme: originalScheme,
            headers: headers,
            mimeType: result.mimeType,
            onError: { [weak self] message in
                Task { @MainActor in
                    self?.playerErrorMessage = message
                    self?.playerStatusText = "Stream rejected"
                }
            },
            onDiagnostic: { [weak self] line in
                NSLog("[MetrolistStream] \(line)")
                Task { @MainActor in
                    let current = self?.streamDebugText ?? ""
                    let next = current.isEmpty ? line : current + "\n" + line
                    self?.streamDebugText = String(next.suffix(2000))
                }
            },
            refreshUpstream: { [weak self] in
                guard let self else { return nil }
                return await self.refetchStreamURL(videoId: videoId)
            }
        )
        streamLoader = loader
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue.main)
        return asset
    }

    private func makeStreamHeaders(result: PlaybackResolveResult) -> [String: String] {
        var headers = [
            "Accept": "*/*",
            "Accept-Language": "en-US,en;q=0.9",
        ]

        if !result.streamUserAgent.isEmpty {
            headers["User-Agent"] = result.streamUserAgent
        }

        return headers
    }

    private func configureAndPlay(_ item: AVPlayerItem) {
        item.preferredForwardBufferDuration = 0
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
        playbackStartGeneration += 1
        itemStatusObservation = nil
        timeControlStatusObservation = nil
        bufferEmptyObservation = nil
        likelyToKeepUpObservation = nil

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
        streamLoader?.cancelAll()
        streamLoader = nil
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
                    self?.playerErrorMessage = Self.playerItemErrorText(item) ?? "AVPlayerItem failed"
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
                self?.updateNowPlayingPlaybackState()
            }
        }

        periodicTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                self?.playbackElapsedText = Self.formatPlaybackTime(time.seconds)
                self?.updateNowPlayingPlaybackState()
            }
        }

        bufferEmptyObservation = item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] item, _ in
            if item.isPlaybackBufferEmpty {
                Task { @MainActor in
                    self?.streamDebugText = ((self?.streamDebugText ?? "") + "\nbuffer EMPTY @ \(self?.playbackElapsedText ?? "?")")
                }
            }
        }
        likelyToKeepUpObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
            if item.isPlaybackLikelyToKeepUp {
                Task { @MainActor in
                    self?.streamDebugText = ((self?.streamDebugText ?? "") + "\nbuffer OK @ \(self?.playbackElapsedText ?? "?")")
                }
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

    private static func playerItemErrorText(_ item: AVPlayerItem) -> String? {
        if let event = item.errorLog()?.events.last {
            let status = event.errorStatusCode == 0 ? nil : "HTTP \(event.errorStatusCode)"
            let comment = event.errorComment?.takeIfNotEmpty()
            if let combined = [status, comment].compactMap({ $0 }).joined(separator: ": ").takeIfNotEmpty() {
                return combined
            }
        }

        guard let error = item.error as NSError? else {
            return nil
        }

        let description = error.localizedDescription
        let domainCode = "\(error.domain) \(error.code)"
        let underlying = (error.userInfo[NSUnderlyingErrorKey] as? NSError).map { underlyingError in
            "underlying \(underlyingError.domain) \(underlyingError.code): \(underlyingError.localizedDescription)"
        }

        return [description.takeIfNotEmpty(), domainCode, underlying]
            .compactMap { $0 }
            .joined(separator: " — ")
            .takeIfNotEmpty()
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
            return "YouTube Unavailable"
        }

        return "Search Failed"
    }

    var errorIcon: String {
        errorTitle == "YouTube Unavailable" ? "network.slash" : "exclamationmark.triangle"
    }
}

private extension String {
    func takeIfNotEmpty() -> String? {
        isEmpty ? nil : self
    }
}

private extension Optional where Wrapped == String {
    func takeIfNotEmpty() -> String? {
        guard let value = self, !value.isEmpty else {
            return nil
        }
        return value
    }
}

private final class StreamResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let customScheme = "metrolist-stream"
    private static let chunkSize: Int64 = 1_048_576

    private let originalScheme: String
    private let headers: [String: String]
    private let preferredContentType: String?
    private let onError: (String) -> Void
    private let onDiagnostic: (String) -> Void
    private let refreshUpstream: (() async -> URL?)?
    private let session: URLSession
    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var firstErrorReported = false
    private var sequence = 0
    private var totalContentLength: Int64?
    private var firstResponseLogged = false
    private var currentUpstreamURL: URL?

    init(originalScheme: String,
         headers: [String: String],
         mimeType: String,
         onError: @escaping (String) -> Void,
         onDiagnostic: @escaping (String) -> Void,
         refreshUpstream: (() async -> URL?)? = nil) {
        self.originalScheme = originalScheme
        self.headers = headers
        self.preferredContentType = StreamResourceLoader.utiIdentifier(forMimeType: mimeType)
        self.onError = onError
        self.onDiagnostic = onDiagnostic
        self.refreshUpstream = refreshUpstream
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)
        super.init()
    }

    private func upstreamURL(fallback: URL) -> URL {
        lock.lock()
        defer { lock.unlock() }
        return currentUpstreamURL ?? fallback
    }

    private func refreshUpstreamURL(label: String) async -> Bool {
        guard let refresh = refreshUpstream else { return false }
        onDiagnostic("\(label) refreshing upstream URL…")
        guard let newURL = await refresh() else {
            onDiagnostic("\(label) upstream refresh failed")
            return false
        }
        lock.lock()
        currentUpstreamURL = newURL
        firstResponseLogged = false
        lock.unlock()
        onDiagnostic("\(label) upstream refreshed host=\(newURL.host ?? "?")")
        return true
    }

    private static func utiIdentifier(forMimeType mimeType: String) -> String? {
        let baseMime = mimeType
            .split(separator: ";")
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        guard let base = baseMime, !base.isEmpty else {
            return nil
        }
        return UTType(mimeType: base)?.identifier
    }

    func cancelAll() {
        lock.lock()
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        lock.unlock()
        for task in tasks {
            task.cancel()
        }
        session.invalidateAndCancel()
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        let key = ObjectIdentifier(loadingRequest)
        let task = Task { [weak self] in
            await self?.handle(loadingRequest)
            self?.lock.lock()
            self?.activeTasks.removeValue(forKey: key)
            self?.lock.unlock()
        }
        lock.lock()
        activeTasks[key] = task
        lock.unlock()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let key = ObjectIdentifier(loadingRequest)
        lock.lock()
        let task = activeTasks.removeValue(forKey: key)
        lock.unlock()
        task?.cancel()
    }

    private func handle(_ loadingRequest: AVAssetResourceLoadingRequest) async {
        guard let requestURL = loadingRequest.request.url,
              var components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false) else {
            loadingRequest.finishLoading(with: NSError(domain: "Metrolist.StreamLoader", code: -1))
            return
        }
        components.scheme = originalScheme
        guard let initialUpstream = components.url else {
            loadingRequest.finishLoading(with: NSError(domain: "Metrolist.StreamLoader", code: -2))
            return
        }
        lock.lock()
        if currentUpstreamURL == nil {
            currentUpstreamURL = initialUpstream
        }
        lock.unlock()

        lock.lock()
        sequence += 1
        let baseLabel = "#\(sequence)"
        let knownTotal = totalContentLength
        lock.unlock()

        // Always ensure we know the total file size before responding —
        // AVPlayer needs it set on the contentInformationRequest, otherwise
        // it assumes the asset is as short as the first delivered chunk.
        if knownTotal == nil {
            do {
                _ = try await probeTotalLength(url: upstreamURL(fallback: initialUpstream), label: baseLabel)
            } catch {
                await finishWithError(loadingRequest, label: baseLabel, error: error)
                return
            }
        }

        lock.lock()
        let total = totalContentLength
        lock.unlock()

        // Determine byte window for this loadingRequest.
        let start: Int64
        let end: Int64
        if let dataRequest = loadingRequest.dataRequest {
            start = dataRequest.requestedOffset
            if dataRequest.requestsAllDataToEndOfResource {
                guard let total else {
                    await finishWithError(loadingRequest, label: baseLabel, error: NSError(domain: "Metrolist.StreamLoader", code: -13, userInfo: [NSLocalizedDescriptionKey: "Unknown total length"]))
                    return
                }
                end = total - 1
            } else {
                end = start + Int64(dataRequest.requestedLength) - 1
            }
        } else {
            // contentInformationRequest only — already probed.
            applyContentInformation(to: loadingRequest)
            loadingRequest.finishLoading()
            return
        }

        applyContentInformation(to: loadingRequest)

        onDiagnostic("\(baseLabel) window=\(start)-\(end) chunked")

        var currentOffset = start
        var chunkIndex = 0
        while currentOffset <= end {
            if Task.isCancelled { return }
            let chunkEnd = min(currentOffset + StreamResourceLoader.chunkSize - 1, end)
            chunkIndex += 1
            let label = "\(baseLabel).\(chunkIndex)"
            do {
                let data = try await fetchChunk(start: currentOffset, end: chunkEnd, label: label, loadingRequest: loadingRequest)
                if data.isEmpty {
                    break
                }
                loadingRequest.dataRequest?.respond(with: data)
                currentOffset += Int64(data.count)
            } catch is CancellationError {
                return
            } catch {
                await finishWithError(loadingRequest, label: label, error: error)
                return
            }
        }

        loadingRequest.finishLoading()
    }

    private func applyContentInformation(to loadingRequest: AVAssetResourceLoadingRequest) {
        guard let info = loadingRequest.contentInformationRequest else { return }
        if let uti = preferredContentType {
            info.contentType = uti
        }
        lock.lock()
        let total = totalContentLength
        lock.unlock()
        if let total {
            info.contentLength = total
        }
        info.isByteRangeAccessSupported = true
    }

    private func probeTotalLength(url: URL, label: String) async throws -> Int64 {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        onDiagnostic("\(label) probe bytes=0-1")
        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NSError(domain: "Metrolist.StreamLoader", code: -10, userInfo: [NSLocalizedDescriptionKey: "Probe missing HTTP response"])
        }
        if !(200..<300).contains(httpResponse.statusCode) {
            let ct = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "n/a"
            let message = "Probe HTTP \(httpResponse.statusCode) (\(ct))"
            reportFirstError(message)
            throw NSError(domain: "Metrolist.StreamLoader", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard let contentRange = httpResponse.value(forHTTPHeaderField: "Content-Range"),
              let totalString = contentRange.split(separator: "/").last,
              let total = Int64(totalString) else {
            throw NSError(domain: "Metrolist.StreamLoader", code: -11, userInfo: [NSLocalizedDescriptionKey: "Probe missing Content-Range"])
        }
        lock.lock()
        if totalContentLength == nil {
            totalContentLength = total
        }
        lock.unlock()
        onDiagnostic("\(label) total=\(total) bytes")
        return total
    }

    private func fetchChunk(start: Int64,
                            end: Int64,
                            label: String,
                            loadingRequest: AVAssetResourceLoadingRequest) async throws -> Data {
        for attempt in 1...2 {
            let url = upstreamURL(fallback: currentUpstreamURL ?? URL(string: "https://invalid.invalid")!)
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
            let (data, response) = try await session.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw NSError(domain: "Metrolist.StreamLoader", code: -12, userInfo: [NSLocalizedDescriptionKey: "Chunk missing HTTP response"])
            }

            var shouldLog = false
            lock.lock()
            if !firstResponseLogged {
                firstResponseLogged = true
                shouldLog = true
            }
            lock.unlock()

            if shouldLog || !(200..<300).contains(httpResponse.statusCode) {
                let ct = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "n/a"
                let len = httpResponse.value(forHTTPHeaderField: "Content-Length") ?? "?"
                let range = httpResponse.value(forHTTPHeaderField: "Content-Range") ?? "—"
                onDiagnostic("\(label) HTTP \(httpResponse.statusCode) ct=\(ct) len=\(len) range=\(range) bytes=\(data.count)")
                if shouldLog, !data.isEmpty {
                    onDiagnostic("first16=" + StreamResourceLoader.previewBytes(data))
                }
            }

            if (200..<300).contains(httpResponse.statusCode) {
                return data
            }

            // 403 → URL has likely been exhausted by googlevideo. Try refreshing once.
            if httpResponse.statusCode == 403, attempt == 1 {
                if await refreshUpstreamURL(label: label) {
                    continue
                }
            }

            let ct = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "n/a"
            let message = "Stream HTTP \(httpResponse.statusCode) (\(ct))"
            reportFirstError(message)
            throw NSError(domain: "Metrolist.StreamLoader", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }

        throw NSError(domain: "Metrolist.StreamLoader", code: -14, userInfo: [NSLocalizedDescriptionKey: "Chunk retry exhausted"])
    }

    private func finishWithError(_ loadingRequest: AVAssetResourceLoadingRequest, label: String, error: Error) async {
        let nsError = error as NSError
        onDiagnostic("\(label) ✗ \(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
        reportFirstError("Stream: \(nsError.localizedDescription)")
        loadingRequest.finishLoading(with: error)
    }

    private static func previewBytes(_ data: Data) -> String {
        let limit = min(16, data.count)
        let prefix = data.prefix(limit)
        let hex = prefix.map { String(format: "%02x", $0) }.joined(separator: " ")
        let ascii = String(bytes: prefix.map { (0x20...0x7e).contains($0) ? $0 : 0x2e }, encoding: .ascii) ?? ""
        return "\(hex) | \(ascii)"
    }

    private func reportFirstError(_ message: String) {
        lock.lock()
        let alreadyReported = firstErrorReported
        firstErrorReported = true
        lock.unlock()
        guard !alreadyReported else { return }
        onError(message)
    }
}

@MainActor
private final class YouTubePoTokenService: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView?
    private var initializationContinuation: CheckedContinuation<Void, Error>?
    private var tokenContinuations: [String: CheckedContinuation<String, Error>] = [:]
    private var visitorData: String?
    private var minterSessionId: String?
    private var streamingPoToken: String?
    private var expirationDate: Date = .distantPast

    struct WebPoTokenSet {
        let visitorData: String
        let playerRequestPoToken: String
        let streamingDataPoToken: String
    }

    func webPoTokens(videoId: String) async throws -> WebPoTokenSet {
        let sessionId = try await fetchVisitorData()
        try await prepareMinter(sessionId: sessionId)
        let playerRequestPoToken = try await generatePoToken(identifier: sessionId)
        let streamingDataPoToken = try await generatePoToken(identifier: videoId)
        streamingPoToken = playerRequestPoToken
        return WebPoTokenSet(
            visitorData: sessionId,
            playerRequestPoToken: playerRequestPoToken,
            streamingDataPoToken: streamingDataPoToken,
        )
    }

    func streamingPoToken(videoId: String) async throws -> String {
        let sessionId = try await fetchVisitorData()

        if let streamingPoToken,
           minterSessionId == sessionId,
           Date() < expirationDate {
            return streamingPoToken
        }

        try await prepareMinter(sessionId: sessionId)
        let token = try await generatePoToken(identifier: sessionId)
        streamingPoToken = token
        _ = try? await generatePoToken(identifier: videoId)
        return token
    }

    private func fetchVisitorData() async throws -> String {
        if let visitorData {
            return visitorData
        }

        var request = URLRequest(url: URL(string: "https://www.youtube.com/sw.js_data")!)
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw PoTokenError("Visitor data request failed")
        }

        guard let text = String(data: data, encoding: .utf8), text.count > 5 else {
            throw PoTokenError("Visitor data response was empty")
        }

        let jsonText = String(text.dropFirst(5))
        let json = try JSONSerialization.jsonObject(with: Data(jsonText.utf8))
        guard let visitor = Self.findVisitorData(in: json) else {
            throw PoTokenError("Visitor data was not found")
        }

        visitorData = visitor
        return visitor
    }

    private func prepareMinter(sessionId: String) async throws {
        if webView != nil,
           minterSessionId == sessionId,
           Date() < expirationDate {
            return
        }

        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        webView = nil
        streamingPoToken = nil
        minterSessionId = sessionId

        let contentController = WKUserContentController()
        contentController.add(self, name: Self.messageHandlerName)
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = Self.webUserAgent
        webView.navigationDelegate = self
        self.webView = webView

        try await withCheckedThrowingContinuation { continuation in
            initializationContinuation = continuation
            webView.loadHTMLString(Self.poTokenHTML, baseURL: URL(string: "https://www.youtube.com"))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            downloadAndRunBotguard()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            failInitialization(error)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            failInitialization(error)
        }
    }

    private func downloadAndRunBotguard() {
        Task {
            do {
                let responseBody = try await makeBotguardServiceRequest(
                    url: "https://www.youtube.com/api/jnn/v1/Create",
                    body: "[ \"\(Self.requestKey)\" ]"
                )
                let challengeData = try Self.parseChallengeData(responseBody)
                try await evaluateJavaScript(
                    """
                    try {
                        data = \(challengeData)
                        runBotGuard(data).then(function (result) {
                            this.webPoSignalOutput = result.webPoSignalOutput
                            window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                type: "runBotguardResult",
                                botguardResponse: result.botguardResponse
                            })
                        }, function (error) {
                            window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                type: "initializationError",
                                error: String(error) + "\\n" + (error.stack || "")
                            })
                        })
                    } catch (error) {
                        window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                            type: "initializationError",
                            error: String(error) + "\\n" + (error.stack || "")
                        })
                    }
                    """
                )
            } catch {
                failInitialization(error)
            }
        }
    }

    private func handleRunBotguardResult(_ botguardResponse: String) {
        Task {
            do {
                let escapedResponse = Self.jsonStringLiteral(botguardResponse)
                let responseBody = try await makeBotguardServiceRequest(
                    url: "https://www.youtube.com/api/jnn/v1/GenerateIT",
                    body: "[ \"\(Self.requestKey)\", \(escapedResponse) ]"
                )
                let (integrityToken, expiresInSeconds) = try Self.parseIntegrityTokenData(responseBody)
                expirationDate = Date().addingTimeInterval(TimeInterval(max(0, expiresInSeconds - 600)))
                try await evaluateJavaScript(
                    """
                    try {
                        this.integrityToken = \(integrityToken)
                        createPoTokenMinter(webPoSignalOutput, integrityToken).then(function() {
                            window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                type: "minterCreated"
                            })
                        }).catch(function(error) {
                            window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                type: "initializationError",
                                error: String(error) + "\\n" + (error.stack || "")
                            })
                        })
                    } catch (error) {
                        window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                            type: "initializationError",
                            error: String(error) + "\\n" + error.stack
                        })
                    }
                    """
                )
            } catch {
                failInitialization(error)
            }
        }
    }

    private func generatePoToken(identifier: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            tokenContinuations[identifier] = continuation
            Task {
                do {
                    try await evaluateJavaScript(
                        """
                        try {
                            identifier = \(Self.jsonStringLiteral(identifier))
                            u8Identifier = \(Self.newUint8Array(Array(identifier.utf8)))
                            obtainPoToken(u8Identifier).then(function(poTokenU8) {
                                window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                    type: "poTokenResult",
                                    identifier: identifier,
                                    poTokenU8: poTokenU8.join(",")
                                })
                            }).catch(function(error) {
                                window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                    type: "poTokenError",
                                    identifier: identifier,
                                    error: String(error) + "\\n" + (error.stack || "")
                                })
                            })
                        } catch (error) {
                            window.webkit.messageHandlers.\(Self.messageHandlerName).postMessage({
                                type: "poTokenError",
                                identifier: identifier,
                                error: String(error) + "\\n" + error.stack
                            })
                        }
                        """
                    )
                } catch {
                    tokenContinuations.removeValue(forKey: identifier)?.resume(throwing: error)
                }
            }
        }
    }

    private func evaluateJavaScript(_ script: String) async throws {
        guard let webView else {
            throw PoTokenError("Token web view is not ready")
        }

        do {
            let _: Any? = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
                webView.evaluateJavaScript(script) { result, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: result)
                    }
                }
            }
        } catch {
            // WKErrorJavaScriptResultTypeIsUnsupported (code 5) — our scripts return Promises
            // that the bridge can't serialize. The actual PoToken arrives via messageHandler,
            // so this error is benign.
            let nsError = error as NSError
            if nsError.domain == "WKErrorDomain" && nsError.code == 5 {
                return
            }
            throw error
        }
    }

    private func makeBotguardServiceRequest(url: String, body: String) async throws -> String {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        request.setValue(Self.webUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.googleAPIKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw PoTokenError("BotGuard request failed")
        }

        return String(data: data, encoding: .utf8) ?? ""
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in
            guard let payload = message.body as? [String: Any],
                  let type = payload["type"] as? String else {
                return
            }

            switch type {
            case "runBotguardResult":
                if let botguardResponse = payload["botguardResponse"] as? String {
                    handleRunBotguardResult(botguardResponse)
                } else {
                    failInitialization(PoTokenError("BotGuard response was empty"))
                }
            case "minterCreated":
                initializationContinuation?.resume()
                initializationContinuation = nil
            case "initializationError":
                failInitialization(PoTokenError(payload["error"] as? String ?? "Token initialization failed"))
            case "poTokenResult":
                guard let identifier = payload["identifier"] as? String,
                      let poTokenU8 = payload["poTokenU8"] as? String else {
                    return
                }
                do {
                    let poToken = try Self.u8ToBase64(poTokenU8)
                    tokenContinuations.removeValue(forKey: identifier)?.resume(returning: poToken)
                } catch {
                    tokenContinuations.removeValue(forKey: identifier)?.resume(throwing: error)
                }
            case "poTokenError":
                guard let identifier = payload["identifier"] as? String else {
                    return
                }
                tokenContinuations.removeValue(forKey: identifier)?.resume(
                    throwing: PoTokenError(payload["error"] as? String ?? "Token mint failed")
                )
            default:
                break
            }
        }
    }

    private func failInitialization(_ error: Error) {
        initializationContinuation?.resume(throwing: error)
        initializationContinuation = nil
        for (_, continuation) in tokenContinuations {
            continuation.resume(throwing: error)
        }
        tokenContinuations.removeAll()
    }

    private static func findVisitorData(in value: Any) -> String? {
        if let string = value as? String,
           string.hasPrefix("Cgt") || string.hasPrefix("Cgs") {
            return string
        }

        if let array = value as? [Any] {
            for item in array {
                if let visitorData = findVisitorData(in: item) {
                    return visitorData
                }
            }
        }

        if let dictionary = value as? [String: Any] {
            for item in dictionary.values {
                if let visitorData = findVisitorData(in: item) {
                    return visitorData
                }
            }
        }

        return nil
    }

    private static func parseChallengeData(_ rawChallengeData: String) throws -> String {
        guard let outer = try JSONSerialization.jsonObject(with: Data(rawChallengeData.utf8)) as? [Any] else {
            throw PoTokenError("Challenge response was invalid")
        }

        let challenge: [Any]
        if outer.count > 1, let scrambled = outer[1] as? String {
            let descrambledBytes = try base64ToBytes(scrambled).map { UInt8((Int($0) + 97) & 0xff) }
            guard let descrambled = String(data: Data(descrambledBytes), encoding: .utf8),
                  let descrambledArray = try JSONSerialization.jsonObject(with: Data(descrambled.utf8)) as? [Any] else {
                throw PoTokenError("Challenge response could not be descrambled")
            }
            challenge = descrambledArray
        } else if let first = outer.first as? [Any] {
            challenge = first
        } else {
            throw PoTokenError("Challenge response did not contain challenge data")
        }

        guard challenge.count > 7,
              let messageId = challenge[0] as? String,
              let interpreterHash = challenge[3] as? String,
              let program = challenge[4] as? String,
              let globalName = challenge[5] as? String,
              let clientExperimentsStateBlob = challenge[7] as? String else {
            throw PoTokenError("Challenge response was incomplete")
        }

        let interpreterJavaScript = (challenge[1] as? [Any])?.first { $0 is String } as? String
        let trustedResourceURL = (challenge[2] as? [Any])?.first { $0 is String } as? String
        let object: [String: Any] = [
            "messageId": messageId,
            "interpreterJavascript": [
                "privateDoNotAccessOrElseSafeScriptWrappedValue": interpreterJavaScript as Any? ?? NSNull(),
                "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue": trustedResourceURL as Any? ?? NSNull(),
            ],
            "interpreterHash": interpreterHash,
            "program": program,
            "globalName": globalName,
            "clientExperimentsStateBlob": clientExperimentsStateBlob,
        ]

        let data = try JSONSerialization.data(withJSONObject: object)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func parseIntegrityTokenData(_ rawIntegrityTokenData: String) throws -> (String, Int) {
        guard let array = try JSONSerialization.jsonObject(with: Data(rawIntegrityTokenData.utf8)) as? [Any],
              let token = array.first as? String,
              let expiresInSeconds = array.dropFirst().first as? Int else {
            throw PoTokenError("Integrity token response was invalid")
        }

        return (newUint8Array(try base64ToBytes(token)), expiresInSeconds)
    }

    private static func u8ToBase64(_ poToken: String) throws -> String {
        let bytes = try poToken.split(separator: ",").map { part -> UInt8 in
            guard let value = UInt8(part.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw PoTokenError("Token byte was invalid")
            }
            return value
        }

        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    private static func base64ToBytes(_ text: String) throws -> [UInt8] {
        var normalized = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: ".", with: "=")

        let padding = normalized.count % 4
        if padding > 0 {
            normalized += String(repeating: "=", count: 4 - padding)
        }

        guard let data = Data(base64Encoded: normalized) else {
            throw PoTokenError("Base64 decode failed")
        }

        return Array(data)
    }

    private static func newUint8Array(_ bytes: [UInt8]) -> String {
        "new Uint8Array([" + bytes.map(String.init).joined(separator: ",") + "])"
    }

    private static func jsonStringLiteral(_ string: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [string])) ?? Data("[]".utf8)
        let json = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(json.dropFirst().dropLast())
    }

    private static let googleAPIKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    private static let requestKey = "O43z0dpjhgX20SCx4KAo"
    private static let messageHandlerName = "poToken"
    private static let webUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.3"
    private static let poTokenHTML =
        """
        <!DOCTYPE html>
        <html lang="en"><head><title></title><script>
        var bgVmFunctions = null;
        var bgVm = null;
        var bgProgram = null;
        var poTokenMinter = null;

        function loadBotGuard(challengeData) {
          bgVm = window[challengeData.globalName];
          bgProgram = challengeData.program;
          bgVmFunctions = null;
          if (!bgVm) throw new Error('[BotGuardClient]: VM not found in the global object');
          if (!bgVm.a) throw new Error('[BotGuardClient]: Could not load program');
          var vmFunctionsCallback = function (asyncSnapshotFunction, shutdownFunction, passEventFunction, checkCameraFunction) {
            bgVmFunctions = {
              asyncSnapshotFunction: asyncSnapshotFunction,
              shutdownFunction: shutdownFunction,
              passEventFunction: passEventFunction,
              checkCameraFunction: checkCameraFunction
            };
          };
          try {
            bgVm.a(bgProgram, vmFunctionsCallback, true, undefined, function () {}, [ [], [] ]);
          } catch (e) {
            throw new Error('[BotGuardClient]: Failed to execute program: ' + e.message);
          }
          return new Promise(function (resolve, reject) {
            var attempts = 0;
            var maxAttempts = 10000;
            var checkInterval = setInterval(function () {
              if (bgVmFunctions && bgVmFunctions.asyncSnapshotFunction) {
                clearInterval(checkInterval);
                resolve({ vmFunctions: bgVmFunctions, vm: bgVm, program: bgProgram });
              } else if (attempts >= maxAttempts) {
                clearInterval(checkInterval);
                reject(new Error('[BotGuardClient]: Timeout waiting for asyncSnapshotFunction'));
              }
              attempts++;
            }, 1);
          });
        }

        function snapshot(botguard, args) {
          return new Promise(function (resolve, reject) {
            if (!botguard.vmFunctions || !botguard.vmFunctions.asyncSnapshotFunction) {
              return reject(new Error('[BotGuardClient]: Async snapshot function not found'));
            }
            try {
              botguard.vmFunctions.asyncSnapshotFunction(
                function (response) { resolve(response); },
                [args.contentBinding, args.signedTimestamp, args.webPoSignalOutput, args.skipPrivacyBuffer]
              );
            } catch (e) {
              reject(new Error('[BotGuardClient]: Snapshot failed: ' + e.message));
            }
          });
        }

        function runBotGuard(challengeData) {
          var interpreterJavascript = challengeData.interpreterJavascript.privateDoNotAccessOrElseSafeScriptWrappedValue;
          if (interpreterJavascript) {
            new Function(interpreterJavascript)();
          } else {
            throw new Error('[BotGuardClient]: Could not load VM - no interpreter JavaScript');
          }
          var webPoSignalOutput = [];
          return loadBotGuard({ globalName: challengeData.globalName, program: challengeData.program })
            .then(function (botguard) {
              return snapshot(botguard, { webPoSignalOutput: webPoSignalOutput });
            }).then(function (botguardResponse) {
              return { webPoSignalOutput: webPoSignalOutput, botguardResponse: botguardResponse };
            });
        }

        async function createPoTokenMinter(webPoSignalOutput, integrityToken) {
          var getMinter = webPoSignalOutput[0];
          if (!getMinter) throw new Error('PMD:Undefined - webPoSignalOutput[0] is not defined');
          if (typeof getMinter !== 'function') throw new Error('PMD:NotFunction - webPoSignalOutput[0] is not a function');
          var minterResult = getMinter(integrityToken);
          poTokenMinter = minterResult && typeof minterResult.then === 'function' ? await minterResult : minterResult;
          if (!poTokenMinter) throw new Error('APF:Undefined - mintCallback is undefined');
          if (typeof poTokenMinter !== 'function') throw new Error('APF:NotFunction - mintCallback is not a function');
        }

        async function obtainPoToken(identifier) {
          if (!poTokenMinter) throw new Error('MNT:NotInit - poTokenMinter was not initialized');
          var mintResult = poTokenMinter(identifier);
          var result = mintResult && typeof mintResult.then === 'function' ? await mintResult : mintResult;
          if (!result) throw new Error('YNJ:Undefined - mint result is undefined');
          if (!(result instanceof Uint8Array)) throw new Error('ODM:Invalid - result is not Uint8Array');
          return result;
        }
        </script></head><body></body></html>
        """
}

private struct PoTokenError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? {
        message
    }
}

#Preview {
    ContentView()
}
