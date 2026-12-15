import AVFoundation
import MediaPlayer
import SwiftUI
import Shared
import UIKit
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    /// Owned by the app (`SearchViewModel.shared`) so CarPlay drives the same player.
    @ObservedObject var viewModel: SearchViewModel
    @State private var selectedTab: Tab = .search

    enum Tab: Hashable {
        case search, library, settings
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            SearchScreen(viewModel: viewModel)
                .safeAreaInset(edge: .bottom) { MiniPlayerBar(viewModel: viewModel) }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(Tab.search)

            LibraryView(viewModel: viewModel)
                .safeAreaInset(edge: .bottom) { MiniPlayerBar(viewModel: viewModel) }
                .tabItem { Label("Library", systemImage: "music.note.list") }
                .tag(Tab.library)

            SettingsView()
                .safeAreaInset(edge: .bottom) { MiniPlayerBar(viewModel: viewModel) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .background(alignment: .topLeading) {
            // YouTube iframe WebView used as the last-resort playback fallback. It MUST be
            // within the visible viewport (not offscreen) for WebKit to treat it as an
            // active media player, so keep it tiny and nearly transparent.
            YouTubeIframePlayerView(player: viewModel.iframePlayer)
                .frame(width: 80, height: 60)
                .opacity(0.001)
                .allowsHitTesting(false)
        }
        .onOpenURL { url in
            // tuneup://now-playing, from tapping the Now Playing widget.
            if url.scheme == TuneUpShared.nowPlayingURL.scheme, url.host == TuneUpShared.nowPlayingURL.host,
               viewModel.selectedPlaybackItem != nil {
                viewModel.isPlaybackSheetPresented = true
            }
        }
        .sheet(isPresented: $viewModel.isPlaybackSheetPresented) {
            NowPlayingView(viewModel: viewModel)
                .presentationDragIndicator(.visible)
        }
        #if DEBUG
        .task {
            await runDebugLaunchHooks()
        }
        #endif
    }

    #if DEBUG
    /// Test hooks driven by launch environment (simctl: SIMCTL_CHILD_<NAME>=…):
    /// - TUNEUP_AUTOPLAY_QUERY=<query>: search and play the first result (queueing the rest).
    /// - TUNEUP_AUTODOWNLOAD=1: download the first result first, then play it offline.
    /// - TUNEUP_OPEN_TAB=library|settings, TUNEUP_OPEN_PLAYER=1: navigate for screenshots.
    /// - TUNEUP_IMPORT_PLAYLIST=<link>: import a YouTube playlist and open it in the Library;
    ///   with TUNEUP_PLAYLIST_PLAY_INDEX=<n>, play its n-th song (rest of the playlist queued).
    @MainActor
    private func runDebugLaunchHooks() async {
        let env = ProcessInfo.processInfo.environment
        switch env["TUNEUP_OPEN_TAB"] {
        case "library": selectedTab = .library
        case "settings": selectedTab = .settings
        default: break
        }
        if let link = env["TUNEUP_IMPORT_PLAYLIST"], !link.isEmpty {
            selectedTab = .library
            do {
                let playlist = PlaylistStore.shared.importPlaylist(try await PlaylistImporter.fetch(link))
                NSLog("[TuneUpPlaylist] imported \"\(playlist.name)\" with \(playlist.songs.count) songs")
                PlaylistStore.shared.revealRequest = playlist.id
                if let index = env["TUNEUP_PLAYLIST_PLAY_INDEX"].flatMap(Int.init), playlist.items.indices.contains(index) {
                    viewModel.play(playlist.items[index], from: playlist.items)
                }
            } catch {
                NSLog("[TuneUpPlaylist] import failed: \(error.localizedDescription)")
            }
        }
        if let query = env["TUNEUP_AUTOPLAY_QUERY"], !query.isEmpty {
            viewModel.query = query
            viewModel.search()
            var first: SearchItem?
            for _ in 0..<60 where first == nil {
                try? await Task.sleep(for: .milliseconds(500))
                first = viewModel.items.first
            }
            guard let first else { return }
            if env["TUNEUP_AUTODOWNLOAD"] == "1" {
                DownloadManager.shared.download(first)
                for _ in 0..<240 where !DownloadManager.shared.isDownloaded(first.id) {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            viewModel.play(first, from: viewModel.items)
            if env["TUNEUP_TEST_ADVANCE"] == "1" {
                // Jump near the end so auto-advance to the next queued song can be observed.
                for _ in 0..<60 where !(viewModel.isPlaying && viewModel.durationSeconds > 10) {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                try? await Task.sleep(for: .seconds(3))
                NSLog("[TuneUpQueue] seeking near end of \(viewModel.currentItem?.title ?? "?")")
                viewModel.seek(to: viewModel.durationSeconds - 4)
            }
        }
        if env["TUNEUP_TEST_RESUME"] == "1" {
            // Press play on a restored session; position should continue from where it was saved.
            try? await Task.sleep(for: .seconds(1))
            viewModel.togglePlayback()
        }
        if env["TUNEUP_OPEN_PLAYER"] == "1" {
            try? await Task.sleep(for: .seconds(2))
            viewModel.isPlaybackSheetPresented = true
        }
    }
    #endif
}

private struct SearchScreen: View {
    @ObservedObject var viewModel: SearchViewModel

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
                    ContentUnavailableView("Search Songs", systemImage: "music.note.list", description: Text("Find a song or artist to start listening."))
                } else {
                    List(viewModel.items, id: \.id) { item in
                        Button {
                            viewModel.play(item, from: viewModel.items)
                        } label: {
                            SearchResultRow(item: item, isCurrent: viewModel.selectedPlaybackItem?.id == item.id)
                        }
                        .buttonStyle(.plain)
                        .songContextMenu(item, viewModel: viewModel)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Search")
            .searchable(text: $viewModel.query, prompt: "Songs, artists")
            .onSubmit(of: .search) {
                viewModel.search()
            }
            .overlay(alignment: .bottom) {
                if viewModel.isLoading && !viewModel.items.isEmpty {
                    ProgressView()
                        .padding(12)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
                }
            }
        }
    }
}

struct SearchResultRow: View {
    let item: SearchItem
    var isCurrent: Bool = false
    var showsDownloadButton: Bool = true
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(urlString: item.thumbnailUrl, size: compact ? 44 : 56)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(2)

                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(compact ? .caption : .subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(compact ? 1 : 2)
                }
            }

            Spacer(minLength: 8)

            if isCurrent {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Now playing")
            }

            if showsDownloadButton {
                DownloadButton(item: item)
            }
        }
        .padding(.vertical, compact ? 2 : 6)
        .contentShape(Rectangle())
    }
}

struct ArtworkView: View {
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
        .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 16 : 8, style: .continuous))
    }
}

struct PlaybackInfoRow: View {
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

/// Playback position, kept apart from SearchViewModel: it changes twice a second, and
/// publishing it from the view model would redraw every screen (and blink open menus).
/// Only the progress views observe this.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var elapsed: Double = 0
    @Published fileprivate(set) var duration: Double = 0
}

@MainActor
final class SearchViewModel: ObservableObject {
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
    var playbackElapsedText: String = "0:00"
    @Published var isResolvingPlayback: Bool = false
    @Published var isPlaybackSheetPresented: Bool = false
    @Published var isPlaying: Bool = false
    @Published var streamDebugText: String?
    /// Songs queued for playback; `queueIndex` points at the current one.
    @Published private(set) var queue: [SearchItem] = [] {
        didSet { updateQueueEntryIDs(from: oldValue) }
    }
    /// One stable id per `queue` entry (a song can be queued twice), for list row identity.
    private(set) var queueEntryIDs: [UUID] = []
    @Published private(set) var queueIndex: Int?
    let clock = PlaybackClock()
    private(set) var elapsedSeconds: Double {
        get { clock.elapsed }
        set { if clock.elapsed != newValue { clock.elapsed = newValue } }
    }
    private(set) var durationSeconds: Double {
        get { clock.duration }
        set { if clock.duration != newValue { clock.duration = newValue } }
    }
    /// Seeks still running; while > 0, position ticks are ignored so the slider doesn't snap back.
    private var activeSeeks = 0
    /// The iframe player reports its old position briefly after a seek; ignore ticks until then.
    private var ignoreIframeTicksUntil = Date.distantPast
    /// Where the last iframe seek is headed: ticks still reporting the old spot (the video
    /// is buffering at the new one) are ignored until it arrives, so the slider doesn't snap back.
    private var iframeSeekTarget: Double?
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var isShuffled = false
    /// Pause was pressed while the stream was still resolving; don't start it when ready.
    @Published private(set) var pausedWhileLoading = false
    /// When the sleep timer will pause playback; `stopsAtEndOfSong` covers the "end of song" option.
    @Published private(set) var sleepTimerEnd: Date?
    @Published private(set) var stopsAtEndOfSong = false

    enum RepeatMode {
        case off, all, one

        var next: RepeatMode {
            switch self {
            case .off: return .all
            case .all: return .one
            case .one: return .off
            }
        }

        var label: String {
            switch self {
            case .off: return "Repeat off"
            case .all: return "Repeat all"
            case .one: return "Repeat one"
            }
        }
    }

    /// Queue order before shuffling, restored when shuffle is turned off.
    private var unshuffledQueue: [SearchItem]?
    private var sleepTimerTask: Task<Void, Never>?

    let iframePlayer = YouTubeIframePlayer()
    /// Position to seek to once the next item is ready (restored session).
    private var pendingResumeSeconds: Double?
    /// The song `pendingResumeSeconds` belongs to; any other song starts from 0.
    private var pendingResumeID: String?
    /// Bumped per search so a slow, older response can't replace newer results.
    private var searchGeneration = 0
    private var lastSessionSave = Date.distantPast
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

    init() {
        restoreSession()
    }

    // MARK: - Queue

    var currentItem: SearchItem? {
        guard let queueIndex, queue.indices.contains(queueIndex) else { return nil }
        return queue[queueIndex]
    }

    /// Carries entry ids across a queue change: entries that stay (or move) keep their id,
    /// new ones get a fresh one. Diffing keeps every mutation site free of id bookkeeping.
    private func updateQueueEntryIDs(from old: [SearchItem]) {
        guard queueEntryIDs.count == old.count else {
            queueEntryIDs = queue.map { _ in UUID() }
            return
        }
        var ids = queueEntryIDs
        var removedIDs: [String: [UUID]] = [:]
        let diff = queue.difference(from: old) { $0.id == $1.id }
        for case let .remove(offset, song, _) in diff.removals.reversed() {
            removedIDs[song.id, default: []].append(ids.remove(at: offset))
        }
        for case let .insert(offset, song, _) in diff.insertions {
            // A song removed and re-inserted (a move) keeps its id.
            ids.insert(removedIDs[song.id]?.popLast() ?? UUID(), at: offset)
        }
        queueEntryIDs = ids
    }

    var hasNext: Bool { (queueIndex ?? -1) + 1 < queue.count }
    var hasPrevious: Bool { (queueIndex ?? 0) > 0 }

    /// Play `item`, queueing the rest of `list` after it (e.g. tapping a search result).
    func play(_ item: SearchItem, from list: [SearchItem]) {
        if let index = list.firstIndex(where: { $0.id == item.id }) {
            queue = list
            queueIndex = index
        } else {
            queue = [item]
            queueIndex = 0
        }
        if isShuffled {
            unshuffledQueue = queue
            // Shuffle the whole list after the tapped song; songs listed above it would
            // otherwise sit behind the current position and never play.
            if let index = queueIndex {
                var rest = queue
                rest.remove(at: index)
                queue = [item] + rest.shuffled()
                queueIndex = 0
            }
        }
        loadAndPlay(item)
    }

    /// Plays `items` from the top in the order shown, turning shuffle mode off.
    func playInOrder(_ items: [SearchItem]) {
        guard let first = items.first else { return }
        isShuffled = false
        unshuffledQueue = nil
        play(first, from: items)
    }

    /// Plays `items` from a random song with shuffle mode on.
    func playShuffled(_ items: [SearchItem]) {
        guard let first = items.randomElement() else { return }
        isShuffled = true
        play(first, from: items)
    }

    func playNext() {
        if !hasNext, repeatMode == .all, !queue.isEmpty {
            jump(to: 0)
            return
        }
        guard hasNext, let queueIndex else {
            // End of queue: rewind and stop.
            seek(to: 0)
            pauseFromRemote()
            playerStatusText = "Ended"
            return
        }
        self.queueIndex = queueIndex + 1
        loadAndPlay(queue[queueIndex + 1])
    }

    /// Called when the current song finishes on its own (not when the user taps Next).
    private func handleTrackEnded() {
        // Checked before repeat-one, so "End of Song" pauses instead of replaying.
        if stopsAtEndOfSong {
            seek(to: 0)
            sleepTimerFired()
            return
        }
        if repeatMode == .one {
            seek(to: 0)
            resumeFromRemote()
            return
        }
        playNext()
    }

    // MARK: - Shuffle / repeat / sleep

    func toggleShuffle() {
        if isShuffled {
            if let original = unshuffledQueue, let current = currentItem {
                let added = queue.filter { item in !original.contains { $0.id == item.id } }
                let kept = original.filter { item in queue.contains { $0.id == item.id } }
                queue = kept + added
                queueIndex = queue.firstIndex { $0.id == current.id } ?? 0
            }
            unshuffledQueue = nil
            isShuffled = false
        } else {
            unshuffledQueue = queue
            shuffleUpcoming()
            isShuffled = true
        }
        saveSession(force: true)
    }

    private func shuffleUpcoming() {
        guard let queueIndex, queueIndex < queue.count else { return }
        let upcoming = queue[(queueIndex + 1)...].shuffled()
        queue = Array(queue[...queueIndex]) + upcoming
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    /// Pauses playback after `minutes`, or at the end of the current song when nil.
    func setSleepTimer(minutes: Int?) {
        cancelSleepTimer()
        guard let minutes else {
            stopsAtEndOfSong = true
            return
        }
        let end = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimerEnd = end
        sleepTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            guard !Task.isCancelled, let self else { return }
            self.sleepTimerFired()
        }
    }

    private func sleepTimerFired() {
        cancelSleepTimer()
        // A song still resolving would start playing after the pause; drop it (Play reloads it).
        if isResolvingPlayback {
            playbackStartGeneration += 1
            isResolvingPlayback = false
        }
        pauseFromRemote()
        playerStatusText = "Sleep timer"
    }

    func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerEnd = nil
        stopsAtEndOfSong = false
    }

    /// Reorders songs in Up Next; offsets are relative to the first upcoming song.
    func moveUpcoming(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard let queueIndex else { return }
        let start = queueIndex + 1
        queue.move(fromOffsets: IndexSet(offsets.map { $0 + start }), toOffset: destination + start)
        NSLog("[TuneUpQueue] move \(Array(offsets)) -> \(destination); next: \(queue.dropFirst(start).prefix(3).map(\.title))")
        saveSession(force: true)
    }

    func clearUpNext() {
        guard let queueIndex else { return }
        queue.removeSubrange((queueIndex + 1)...)
        unshuffledQueue = nil
        isShuffled = false
        saveSession(force: true)
    }

    /// Restarts the song if more than 3 s in; otherwise goes to the previous song.
    func playPrevious() {
        if elapsedSeconds > 3 || !hasPrevious {
            seek(to: 0)
            return
        }
        guard let queueIndex else { return }
        self.queueIndex = queueIndex - 1
        loadAndPlay(queue[queueIndex - 1])
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        loadAndPlay(queue[index])
    }

    func playNextInQueue(_ item: SearchItem) {
        insertUpcoming([item], atEnd: false)
    }

    func addToQueue(_ item: SearchItem) {
        insertUpcoming([item], atEnd: true)
    }

    /// Queues `items` in order: last, or right after the current song. With `previous` (a song
    /// just added this way), right after that one, so songs added one by one keep their order.
    /// Songs already waiting in the queue move instead of appearing twice.
    func insertUpcoming(_ items: [SearchItem], atEnd: Bool, after previous: String? = nil) {
        guard let first = items.first else { return }
        guard let queueIndex else {
            play(first, from: items)
            return
        }
        var seen = Set<String>()
        let added = items.filter { seen.insert($0.id).inserted }
        var upcoming = queue[(queueIndex + 1)...].filter { !seen.contains($0.id) }
        let position = atEnd
            ? upcoming.count
            : upcoming.firstIndex { $0.id == previous }.map { $0 + 1 } ?? 0
        upcoming.insert(contentsOf: added, at: position)
        queue = Array(queue[...queueIndex]) + upcoming
        saveSession(force: true)
    }

    func removeFromQueue(at index: Int) {
        guard let queueIndex, queue.indices.contains(index), index != queueIndex else { return }
        queue.remove(at: index)
        if index < queueIndex { self.queueIndex = queueIndex - 1 }
        saveSession(force: true)
    }

    /// Start the given item: offline file if downloaded, otherwise stream.
    /// `resume` is true only for pressing Play on the restored session; choosing a song
    /// (tap, next, previous, jump) always starts it from the beginning.
    private func loadAndPlay(_ item: SearchItem, resume: Bool = false) {
        NSLog("[TuneUpQueue] play index=\(queueIndex ?? -1)/\(queue.count) id=\(item.id) title=\(item.title)")
        LibraryStore.shared.recordPlay(item)
        pausedWhileLoading = false
        iframeSeekTarget = nil
        durationSeconds = Self.parseDurationSeconds(item.duration) ?? 0
        // The restored position only applies to the restored song, and never past its end.
        if !resume || pendingResumeID != item.id
            || (durationSeconds > 0 && (pendingResumeSeconds ?? 0) > durationSeconds - 2) {
            pendingResumeSeconds = nil
        }
        pendingResumeID = nil
        elapsedSeconds = pendingResumeSeconds ?? 0
        resolvePlayback(for: item)
        saveSession(force: true)
    }

    // MARK: - Session restore

    private func restoreSession() {
        guard let session = LibraryStore.shared.loadSession() else { return }
        queue = session.queue.map(\.searchItem)
        queueIndex = session.index
        let item = queue[session.index]
        selectedPlaybackItem = item
        elapsedSeconds = session.position
        durationSeconds = Self.parseDurationSeconds(item.duration) ?? 0
        playbackElapsedText = Self.formatPlaybackTime(session.position)
        pendingResumeSeconds = session.position > 1 ? session.position : nil
        pendingResumeID = item.id
        playerStatusText = "Paused"
    }

    private func saveSession(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastSessionSave) > 5 else { return }
        lastSessionSave = Date()
        LibraryStore.shared.saveSession(queue: queue, index: queueIndex ?? 0, position: elapsedSeconds)
    }

    /// True when the current song is playing through the hidden iframe fallback.
    private var isIframeActive: Bool {
        player == nil && playbackResult?.sourceClient == "YouTube iframe"
    }

    func search() {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            searchGeneration += 1
            isLoading = false
            items = []
            errorMessage = nil
            hasSearched = false
            return
        }

        isLoading = true
        errorMessage = nil
        hasSearched = true
        searchGeneration += 1
        let generation = searchGeneration

        searchService.search(
            query: trimmedQuery,
            onSuccess: { [weak self] result in
                Task { @MainActor in
                    guard let self, generation == self.searchGeneration else { return }
                    self.items = result.items
                    self.isLoading = false
                }
            },
            onFailure: { [weak self] message in
                Task { @MainActor in
                    guard let self, generation == self.searchGeneration else { return }
                    self.errorMessage = message
                    self.isLoading = false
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
                // Restored position: AVPlayer applies it at .readyToPlay; the iframe can only
                // seek once its video is playing.
                if let resume = self.pendingResumeSeconds, self.isIframeActive {
                    self.pendingResumeSeconds = nil
                    self.seek(to: resume)
                }
            case .paused:
                self.isPlaying = false
                self.playerStatusText = "Paused"
            case .buffering:
                self.isPlaying = false
                self.playerStatusText = "Buffering"
            case .ended:
                self.isPlaying = false
                self.playerStatusText = "Ended"
                self.handleTrackEnded()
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
                guard self.isIframeActive else { continue }
                // Until a restored position is applied, keep showing (and saving) it, not 0.
                if let target = self.iframeSeekTarget {
                    if abs(self.iframePlayer.currentTime - target) < 2.5 || Date() >= self.ignoreIframeTicksUntil {
                        self.iframeSeekTarget = nil
                    }
                }
                if self.iframeSeekTarget == nil, self.pendingResumeSeconds == nil {
                    self.elapsedSeconds = self.iframePlayer.currentTime
                }
                if self.iframePlayer.duration > 0 { self.durationSeconds = self.iframePlayer.duration }
                self.saveSession()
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
        updateNowPlayingMetadata(item: item, durationText: synthetic.durationText)
        iframePlayer.loadVideo(videoId: item.id, autoplay: !pausedWhileLoading)
        pausedWhileLoading = false
        NSLog("[TuneUpIframe] loadVideo id=\(item.id)")
    }

    func resolvePlayback(for item: SearchItem) {
        if let fileURL = DownloadManager.shared.localAudioURL(for: item.id) {
            playLocalFile(item: item, url: fileURL)
        } else {
            playUsingHls(item: item)
        }
    }

    /// Offline playback of a downloaded .m4a. Same AVPlayer pipeline as streaming, so
    /// background audio and lock-screen controls behave identically.
    func playLocalFile(item: SearchItem, url: URL) {
        NSLog("[TuneUpDownload] playing local file id=\(item.id)")
        iframePlayer.stop()
        clearPlayer(deactivateSession: false)
        selectedPlaybackItem = item
        playbackErrorMessage = nil
        playerErrorMessage = nil
        playerStatusText = nil
        playbackElapsedText = "0:00"
        streamDebugText = nil
        isResolvingPlayback = false

        let result = PlaybackResolveResult(
            videoId: item.id,
            title: item.title,
            author: item.artists.isEmpty ? nil : item.artists,
            durationText: item.duration,
            streamUrl: url.absoluteString,
            signatureCipher: nil,
            mimeType: "audio/mp4 (downloaded)",
            bitrateText: "—",
            contentLengthText: nil,
            expiresInSecondsText: nil,
            audioQuality: nil,
            sourceClient: "Offline",
            streamUserAgent: "",
            requiresStreamPoToken: false,
            requiresNTransform: false
        )
        playbackResult = result

        if let setupError = activateAudioSession() {
            playerErrorMessage = "Audio setup failed: \(setupError.localizedDescription)"
            playerStatusText = "Audio setup failed"
            return
        }
        registerRemoteCommandsIfNeeded()
        updateNowPlayingMetadata(item: item, durationText: result.durationText)
        // Precise timing makes AVFoundation scan the file instead of estimating its
        // duration, which matters for downloads still in fragmented (DASH) form.
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        configureAndPlay(AVPlayerItem(asset: asset))
    }

    /// Primary playback path: resolve the IOS client's HLS manifest, pick the audio-only
    /// rendition, and play it with AVPlayer. AVPlayer keeps playing in the background and
    /// drives the lock-screen controls; HLS segments aren't hit by the ~1 MB throttle.
    func playUsingHls(item: SearchItem) {
        NSLog("[TuneUpHLS] resolve id=\(item.id) title=\(item.title)")
        iframePlayer.stop()
        clearPlayer(deactivateSession: false)
        selectedPlaybackItem = item
        playbackResult = nil
        playbackErrorMessage = nil
        playerErrorMessage = nil
        playerStatusText = nil
        playbackElapsedText = "0:00"
        streamDebugText = nil
        isResolvingPlayback = true
        let generation = playbackStartGeneration
        #if DEBUG
        // Test hook: skip HLS so the iframe fallback can be exercised.
        if ProcessInfo.processInfo.environment["TUNEUP_FORCE_IFRAME"] == "1" {
            playUsingIframe(item: item)
            return
        }
        #endif

        playbackService.resolveHls(
            videoId: item.id,
            onSuccess: { [weak self] result in
                Task { @MainActor in
                    guard let self, generation == self.playbackStartGeneration else { return }
                    await self.startHlsPlayback(item: item, result: result, generation: generation)
                }
            },
            onFailure: { [weak self] message in
                NSLog("[TuneUpHLS] resolve failed: \(message) — falling back to iframe player")
                Task { @MainActor in
                    guard let self, generation == self.playbackStartGeneration else { return }
                    // Not every video gets an HLS manifest from the IOS client. Fall back to
                    // the iframe player (foreground-only) rather than failing outright.
                    self.playUsingIframe(item: item)
                }
            },
            onLog: { line in
                NSLog("[TuneUpHLS] \(line)")
            }
        )
    }

    private func startHlsPlayback(item: SearchItem, result: PlaybackResolveResult, generation: Int) async {
        guard let masterURL = URL(string: result.streamUrl) else {
            playbackErrorMessage = "Invalid HLS manifest URL"
            isResolvingPlayback = false
            return
        }

        let audioURL = await Self.audioOnlyPlaylistURL(masterURL: masterURL)
        guard generation == playbackStartGeneration else { return }
        NSLog("[TuneUpHLS] playing \(audioURL == masterURL ? "master" : "audio-only") playlist")

        playbackResult = result
        isResolvingPlayback = false

        if let setupError = activateAudioSession() {
            playerErrorMessage = "Audio setup failed: \(setupError.localizedDescription)"
            playerStatusText = "Audio setup failed"
            return
        }
        registerRemoteCommandsIfNeeded()
        updateNowPlayingMetadata(item: item, durationText: result.durationText)
        configureAndPlay(AVPlayerItem(url: audioURL))
    }

    /// YouTube's HLS master playlist lists audio-only renditions as `#EXT-X-MEDIA:TYPE=AUDIO`
    /// entries. Playing one directly avoids downloading video. Group 234 is ~128 kbps AAC,
    /// 233 is ~48 kbps HE-AAC. Falls back to the master playlist if parsing fails.
    nonisolated static func audioOnlyPlaylistURL(masterURL: URL) async -> URL {
        do {
            let (data, _) = try await URLSession.shared.data(from: masterURL)
            guard let text = String(data: data, encoding: .utf8) else { return masterURL }
            var renditions: [(group: Int, url: URL)] = []
            for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
                guard let uri = attributeValue("URI", in: line), let url = URL(string: uri) else { continue }
                let group = attributeValue("GROUP-ID", in: line).flatMap { Int($0) } ?? 0
                renditions.append((group, url))
            }
            // Higher GROUP-ID = higher bitrate (234 ≈ 128 kbps AAC, 233 ≈ 48 kbps HE-AAC).
            let pick = AppSettings.streamQuality == .dataSaver
                ? renditions.min(by: { $0.group < $1.group })
                : renditions.max(by: { $0.group < $1.group })
            return pick?.url ?? masterURL
        } catch {
            NSLog("[TuneUpHLS] master playlist fetch failed: \(error.localizedDescription)")
            return masterURL
        }
    }

    nonisolated private static func attributeValue(_ name: String, in line: Substring) -> String? {
        guard let range = line.range(of: "\(name)=\"") else { return nil }
        let rest = line[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    func resolvePlaybackLegacy(for item: SearchItem) {
        NSLog("[TuneUpStream] resolvePlayback id=\(item.id) title=\(item.title)")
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
                NSLog("[TuneUpStream] minted web tokens visitor=\(tokens?.visitorData.prefix(12) ?? "?")")
            } catch {
                NSLog("[TuneUpStream] PoToken mint failed: \(error.localizedDescription) — falling back to non-WEB clients")
                tokens = nil
            }
            self.streamingDataPoToken = tokens?.streamingDataPoToken

            let sigTimestamp = Self.webRemixSignatureTimestamp

            self.playbackService.resolve(
                videoId: item.id,
                onSuccess: { [weak self] result in
                    NSLog("[TuneUpStream] resolved client=\(result.sourceClient) mime=\(result.mimeType) bitrate=\(result.bitrateText) cipher=\(result.signatureCipher != nil) needsN=\(result.requiresNTransform)")
                    Task { @MainActor in
                        guard let self else { return }
                        do {
                            let prepared = try await self.prepareStreamUrl(result: result)
                            self.playbackResult = prepared
                            self.isResolvingPlayback = false
                            self.startPlayback(with: prepared)
                        } catch {
                            NSLog("[TuneUpStream] cipher pipeline failed: \(error.localizedDescription)")
                            self.playbackErrorMessage = "Stream prep failed: \(error.localizedDescription)"
                            self.isResolvingPlayback = false
                        }
                    }
                },
                onFailure: { [weak self] message in
                    NSLog("[TuneUpStream] resolve failed: \(message)")
                    Task { @MainActor in
                        self?.playbackErrorMessage = message
                        self?.isResolvingPlayback = false
                    }
                },
                onLog: { line in
                    NSLog("[TuneUpStream] \(line)")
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
                NSLog("[TuneUpCipher] obtain bundle failed: \(error.localizedDescription)")
                throw error
            }

            if let cipher = result.signatureCipher {
                if bundle.canDescramble {
                    url = try bundle.deobfuscateSignatureCipher(cipher)
                    NSLog("[TuneUpCipher] signature deobfuscated")
                } else {
                    throw CipherError.sigFunctionNotFound
                }
            }

            if result.requiresNTransform || url.contains("&n=") || url.contains("?n=") {
                if bundle.canDescramble {
                    url = try bundle.transformN(in: url)
                    NSLog("[TuneUpCipher] n-transform applied")
                } else {
                    NSLog("[TuneUpCipher] n-transform skipped (no runner) — throttle may kick in")
                }
            }
        }

        if result.requiresStreamPoToken, let pot = streamingDataPoToken, !url.contains("&pot=") && !url.contains("?pot=") {
            let separator = url.contains("?") ? "&" : "?"
            let escaped = pot.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pot
            url = "\(url)\(separator)pot=\(escaped)"
            NSLog("[TuneUpCipher] appended streamingDataPoToken")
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
        // Nothing loaded yet (e.g. restored session after relaunch): start the current song.
        if player == nil && !isIframeActive && !isResolvingPlayback, let item = currentItem {
            loadAndPlay(item, resume: true)
            return
        }
        // Still loading the stream: remember the choice and apply it once the player exists
        // (before, the tap went to the idle iframe player and the song started anyway).
        if isResolvingPlayback {
            pausedWhileLoading.toggle()
            playerStatusText = pausedWhileLoading ? "Paused" : "Loading"
            return
        }
        if let player {
            if player.timeControlStatus == .paused {
                player.play()
            } else {
                player.pause()
            }
            return
        }
        if iframePlayer.isPlaying {
            iframePlayer.pause()
        } else {
            iframePlayer.play()
        }
    }

    func stopPlayback() {
        if player != nil {
            clearPlayer(deactivateSession: true)
        }
        iframePlayer.stop()
        isPlaying = false
        queue = []
        queueIndex = nil
        selectedPlaybackItem = nil
        playbackResult = nil
        pendingResumeSeconds = nil
        isPlaybackSheetPresented = false
        cancelSleepTimer()
        LibraryStore.shared.saveSession(queue: [], index: 0, position: 0)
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
            updateNowPlayingMetadata(item: item, durationText: result.durationText)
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
            NSLog("[TuneUpStream] refetch mint failed: \(error.localizedDescription)")
            mintedTokens = nil
        }
        if let pot = mintedTokens?.streamingDataPoToken {
            await MainActor.run { self.streamingDataPoToken = pot }
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            service.resolve(
                videoId: videoId,
                onSuccess: { result in
                    NSLog("[TuneUpStream] refetch ✓ client=\(result.sourceClient)")
                    continuation.resume(returning: URL(string: result.streamUrl))
                },
                onFailure: { message in
                    NSLog("[TuneUpStream] refetch ✗ \(message)")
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
        // Control Center, the Lock Screen and the car have one pair of buttons beside Play. If the
        // 15 s skip commands are on, they take that spot and Next / Previous disappear.
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.playNext() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in self.playPrevious() }
            return .success
        }
    }

    private func resumeFromRemote() {
        if let player {
            player.play()
        } else if !isIframeActive, !isResolvingPlayback, currentItem != nil {
            togglePlayback() // Restored session: nothing is loaded yet, so load the song.
        } else {
            iframePlayer.play()
        }
    }

    /// Shows the restored song in the car (mini player, Now Playing) before anything has
    /// played, and lets the car's Play button start it.
    func prepareForCarPlay() {
        registerRemoteCommandsIfNeeded()
        guard player == nil, !isIframeActive, !isResolvingPlayback, let item = currentItem else { return }
        updateNowPlayingMetadata(item: item, durationText: item.duration)
        MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsedSeconds
    }

    private func pauseFromRemote() {
        if let player { player.pause() } else { iframePlayer.pause() }
    }

    func seek(to seconds: Double) {
        var target = max(0, seconds)
        if durationSeconds > 1 { target = min(target, durationSeconds - 0.5) }
        elapsedSeconds = target
        if let player {
            let time = CMTime(seconds: target, preferredTimescale: 600)
            // Exact seeks on a local file are cheap; on a stream a little slack is much faster.
            let isLocal = (player.currentItem?.asset as? AVURLAsset)?.url.isFileURL == true
            let tolerance = isLocal ? CMTime.zero : CMTime(seconds: 0.5, preferredTimescale: 600)
            activeSeeks += 1
            player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
                Task { @MainActor in
                    guard let self else { return }
                    self.activeSeeks = max(0, self.activeSeeks - 1)
                    if finished, self.activeSeeks == 0, let current = self.player?.currentTime().seconds, current.isFinite {
                        self.elapsedSeconds = current
                    }
                    self.updateNowPlayingPlaybackState()
                }
            }
            return
        }
        // Nothing playing yet (restored session, or the song is still loading): remember the
        // spot and start there once the player is ready, instead of dropping the seek.
        if !isIframeActive, let item = currentItem {
            pendingResumeSeconds = target > 0.5 ? target : nil
            if !isResolvingPlayback { pendingResumeID = item.id }
            playbackElapsedText = Self.formatPlaybackTime(target)
            saveSession(force: true)
            return
        }
        // Hold the new spot until the video reports it (or give up after 10 s).
        ignoreIframeTicksUntil = Date().addingTimeInterval(10)
        iframeSeekTarget = target
        iframePlayer.seek(to: target)
        updateNowPlayingPlaybackState()
    }

    func skip(by deltaSeconds: Double) {
        let current = player.map { $0.currentTime().seconds } ?? iframePlayer.currentTime
        seek(to: (current.isFinite ? current : 0) + deltaSeconds)
    }

    private func updateNowPlayingMetadata(item: SearchItem, durationText: String?) {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = item.title
        if !item.subtitle.isEmpty {
            info[MPMediaItemPropertyArtist] = item.subtitle
            info[MPMediaItemPropertyAlbumTitle] = item.subtitle
        }
        if let durationSeconds = Self.parseDurationSeconds(durationText) {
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
            loadNowPlayingArtwork(from: urlString, localURL: DownloadManager.shared.localArtworkURL(for: item.id))
        }
    }

    /// `localURL` is a downloaded song's saved artwork, so it also shows offline.
    private func loadNowPlayingArtwork(from urlString: String, localURL: URL?) {
        guard let url = localURL ?? URL(string: urlString) else { return }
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
        let elapsed: Double
        let duration: Double
        let playing: Bool
        if let player {
            elapsed = player.currentTime().seconds
            duration = sanitizedPlayerDuration(player.currentItem?.duration.seconds)
            playing = player.timeControlStatus == .playing
        } else {
            elapsed = iframePlayer.currentTime
            duration = iframePlayer.duration
            playing = iframePlayer.isPlaying
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed.isFinite ? elapsed : 0
        if duration.isFinite && duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func clearNowPlayingInfo() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        nowPlayingArtworkURLString = nil
    }

    /// AVPlayer's duration, unless it is clearly wrong: fragmented MP4 downloads can report
    /// 2x–4x the real length. Then the song's listed duration is used instead.
    private func sanitizedPlayerDuration(_ reported: Double?) -> Double {
        let listed = Self.parseDurationSeconds(currentItem?.duration ?? selectedPlaybackItem?.duration) ?? 0
        guard let reported, reported.isFinite, reported > 0 else { return listed }
        if listed > 0, reported > listed * 1.25 { return listed }
        return reported
    }

    static func parseDurationSeconds(_ text: String?) -> Double? {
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
                NSLog("[TuneUpStream] appended cached streamingDataPoToken")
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
                NSLog("[TuneUpStream] \(line)")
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
                self?.playerStatusText = "Ended"
                self?.handleTrackEnded()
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
        if pausedWhileLoading {
            pausedWhileLoading = false
            isPlaying = false
            playerStatusText = "Paused"
            updateNowPlayingPlaybackState()
            return
        }
        player.play()
        isPlaying = true
        playerStatusText = "Play requested"
    }

    private func clearPlayer(deactivateSession: Bool) {
        playbackStartGeneration += 1
        activeSeeks = 0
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
                    if let resume = self?.pendingResumeSeconds {
                        self?.pendingResumeSeconds = nil
                        self?.player?.seek(to: CMTime(seconds: resume, preferredTimescale: 600))
                    }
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
            #if DEBUG
            if time.seconds.isFinite, Int(time.seconds * 2) % 10 == 0 {
                NSLog("[TuneUpPlayback] t=\(Int(time.seconds))s appState=\(UIApplication.shared.applicationState.rawValue)")
            }
            #endif
            Task { @MainActor in
                guard let self else { return }
                if time.seconds.isFinite, self.activeSeeks == 0 { self.elapsedSeconds = time.seconds }
                let duration = self.sanitizedPlayerDuration(self.player?.currentItem?.duration.seconds)
                if duration > 0 { self.durationSeconds = duration }
                self.saveSession()
                self.playbackElapsedText = Self.formatPlaybackTime(time.seconds)
                self.updateNowPlayingPlaybackState()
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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tuneup-test-tone.wav")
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

    static func formatPlaybackTime(_ seconds: Double) -> String {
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
    static let customScheme = "tuneup-stream"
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
            loadingRequest.finishLoading(with: NSError(domain: "TuneUp.StreamLoader", code: -1))
            return
        }
        components.scheme = originalScheme
        guard let initialUpstream = components.url else {
            loadingRequest.finishLoading(with: NSError(domain: "TuneUp.StreamLoader", code: -2))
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
                    await finishWithError(loadingRequest, label: baseLabel, error: NSError(domain: "TuneUp.StreamLoader", code: -13, userInfo: [NSLocalizedDescriptionKey: "Unknown total length"]))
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
            throw NSError(domain: "TuneUp.StreamLoader", code: -10, userInfo: [NSLocalizedDescriptionKey: "Probe missing HTTP response"])
        }
        if !(200..<300).contains(httpResponse.statusCode) {
            let ct = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "n/a"
            let message = "Probe HTTP \(httpResponse.statusCode) (\(ct))"
            reportFirstError(message)
            throw NSError(domain: "TuneUp.StreamLoader", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard let contentRange = httpResponse.value(forHTTPHeaderField: "Content-Range"),
              let totalString = contentRange.split(separator: "/").last,
              let total = Int64(totalString) else {
            throw NSError(domain: "TuneUp.StreamLoader", code: -11, userInfo: [NSLocalizedDescriptionKey: "Probe missing Content-Range"])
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
                throw NSError(domain: "TuneUp.StreamLoader", code: -12, userInfo: [NSLocalizedDescriptionKey: "Chunk missing HTTP response"])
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
            throw NSError(domain: "TuneUp.StreamLoader", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }

        throw NSError(domain: "TuneUp.StreamLoader", code: -14, userInfo: [NSLocalizedDescriptionKey: "Chunk retry exhausted"])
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
    ContentView(viewModel: .shared)
}
