import AVKit
import MediaPlayer
import Shared
import SwiftUI

/// Compact player pinned above the tab bar. Tap to open Now Playing.
struct MiniPlayerBar: View {
    @ObservedObject var viewModel: SearchViewModel

    var body: some View {
        if let item = viewModel.selectedPlaybackItem {
            VStack(spacing: 0) {
                MiniProgressBar(clock: viewModel.clock)

                HStack(spacing: 12) {
                    Button {
                        viewModel.isPlaybackSheetPresented = true
                    } label: {
                        HStack(spacing: 10) {
                            ArtworkView(urlString: item.thumbnailUrl, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(statusLine(for: item))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("miniPlayer")

                    if viewModel.isResolvingPlayback && !viewModel.pausedWhileLoading {
                        ProgressView()
                            .frame(width: 36, height: 36)
                    } else {
                        Button {
                            viewModel.togglePlayback()
                        } label: {
                            Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2)
                                .frame(width: 36, height: 36)
                        }
                        .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")
                    }

                    Button {
                        viewModel.playNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .frame(width: 36, height: 36)
                    }
                    .disabled(!viewModel.hasNext && viewModel.repeatMode != .all)
                    .accessibilityLabel("Next")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
    }

    private func statusLine(for item: SearchItem) -> String {
        if viewModel.isResolvingPlayback { return "Loading…" }
        if viewModel.playbackErrorMessage != nil || viewModel.playerErrorMessage != nil { return "Couldn't play" }
        return item.artists.isEmpty ? (viewModel.isPlaying ? "Playing" : "Paused") : item.artists
    }
}

/// Full-screen player: artwork over a blurred backdrop, scrubber, transport,
/// volume, and a control bar (shuffle, repeat, AirPlay, sleep timer, queue).
struct NowPlayingView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isQueuePresented = false
    @State private var isCreatingPlaylist = false

    var body: some View {
        ZStack {
            if let item = viewModel.selectedPlaybackItem {
                GeometryReader { proxy in
                    if proxy.size.width > proxy.size.height {
                        landscapeLayout(item, in: proxy.size)
                    } else {
                        let artSize = min(proxy.size.width - 56, proxy.size.height * 0.42)
                        VStack(spacing: 0) {
                            topBar(item)
                            Spacer(minLength: 12)
                            artwork(item, size: artSize)
                            Spacer(minLength: 16)
                            controls(item, spacing: 22, showsVolume: true)
                                .padding(.horizontal, 28)
                                .padding(.bottom, 12)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                ContentUnavailableView("Nothing Playing", systemImage: "music.note")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // As a background the (scaled-to-fill) artwork can't widen the layout.
        .background { backdrop }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $isQueuePresented) {
            QueueSheet(viewModel: viewModel)
                // Taller than .medium: the control bar needs room, and reordering needs
                // a few songs in view.
                .presentationDetents([.fraction(0.68), .large])
                .presentationDragIndicator(.visible)
        }
        .newPlaylistAlert(isPresented: $isCreatingPlaylist, adding: viewModel.selectedPlaybackItem)
    }

    // MARK: Layouts

    private func controls(_ item: SearchItem, spacing: CGFloat, showsVolume: Bool) -> some View {
        VStack(spacing: spacing) {
            titleRow(item)
            scrubber
            transport
            if showsVolume { VolumeControl() }
            controlBar(item)
        }
    }

    /// Landscape: artwork on the left, everything else in a column on the right, so the
    /// transport and control bar stay on screen instead of falling below the fold.
    private func landscapeLayout(_ item: SearchItem, in size: CGSize) -> some View {
        let topBarHeight: CGFloat = 52
        let artSize = max(120, min(size.height - topBarHeight - 24, size.width * 0.4))
        // Short screens (iPhone in landscape is ~370 pt tall) drop the volume slider; the
        // side buttons still work and AirPlay stays in the control bar.
        let showsVolume = size.height >= 380
        return VStack(spacing: 0) {
            topBar(item)
            HStack(spacing: 32) {
                ArtworkView(urlString: item.thumbnailUrl, size: artSize)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 20, y: 10)
                    .scaleEffect(viewModel.isPlaying ? 1 : 0.9)
                    .animation(.spring(response: 0.45, dampingFraction: 0.7), value: viewModel.isPlaying)
                controls(item, spacing: showsVolume ? 12 : 10, showsVolume: showsVolume)
                    .frame(maxWidth: 480)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
    }

    // MARK: Backdrop

    private var backdrop: some View {
        ZStack {
            Color.black
            if let urlString = viewModel.selectedPlaybackItem?.thumbnailUrl,
               let url = URL(string: urlString) {
                Color.clear
                    .overlay {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                    }
                    .clipped()
                    .blur(radius: 60, opaque: true)
                .saturation(1.4)
                .opacity(0.75)
            }
            LinearGradient(
                colors: [.black.opacity(0.15), .black.opacity(0.65)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    // MARK: Sections

    private func topBar(_ item: SearchItem) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")

            Spacer()

            VStack(spacing: 2) {
                Text("NOW PLAYING")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.7))
                if let source = viewModel.playbackResult?.sourceClient {
                    Text(source == "Offline" ? "Downloaded" : "Streaming")
                        .font(.caption.weight(.medium))
                }
            }

            Spacer()

            Menu {
                songMenu(item)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func songMenu(_ item: SearchItem) -> some View {
        Button {
            library.toggleLike(item)
        } label: {
            if library.isLiked(item.id) {
                Label("Remove from Liked", systemImage: "heart.slash")
            } else {
                Label("Like", systemImage: "heart")
            }
        }
        AddToPlaylistMenu(item: item) { isCreatingPlaylist = true }
        if downloads.isDownloaded(item.id) {
            Button(role: .destructive) {
                downloads.delete(item.id)
            } label: {
                Label("Remove Download", systemImage: "trash")
            }
        } else if downloads.states[item.id] == nil {
            Button {
                downloads.download(item)
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
        } else {
            Button {
                downloads.cancel(item.id)
            } label: {
                Label("Cancel Download", systemImage: "stop.circle")
            }
        }
        Divider()
        if let result = viewModel.playbackResult {
            // Static details only: a value that changes while the menu is open makes it blink.
            Text("Format: \(result.mimeType)")
            Text("Source: \(result.sourceClient)")
        }
    }

    private func artwork(_ item: SearchItem, size: CGFloat) -> some View {
        ArtworkView(urlString: item.thumbnailUrl, size: size)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            .scaleEffect(viewModel.isPlaying ? 1 : 0.86)
            .animation(.spring(response: 0.45, dampingFraction: 0.7), value: viewModel.isPlaying)
            .frame(maxWidth: .infinity)
    }

    private func titleRow(_ item: SearchItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.title3.weight(.bold))
                    .lineLimit(1)
                    .accessibilityIdentifier("nowPlayingTitle")
                Text(item.artists.isEmpty ? " " : item.artists)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                library.toggleLike(item)
            } label: {
                Image(systemName: library.isLiked(item.id) ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(library.isLiked(item.id) ? Color.pink : Color.white)
                    .symbolEffect(.bounce, value: library.isLiked(item.id))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(library.isLiked(item.id) ? "Unlike" : "Like")
            .accessibilityIdentifier("likeButton")
        }
        .overlay(alignment: .bottom) {
            if let message = viewModel.playbackErrorMessage ?? viewModel.playerErrorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .offset(y: 18)
            }
        }
    }

    private var scrubber: some View {
        Scrubber(viewModel: viewModel, clock: viewModel.clock)
    }

    private var transport: some View {
        HStack {
            transportButton("gobackward.15", size: 24, label: "Back 15 seconds") {
                viewModel.skip(by: -15)
            }
            Spacer()
            transportButton("backward.fill", size: 30, label: "Previous") {
                viewModel.playPrevious()
            }
            .accessibilityIdentifier("previousTrack")
            Spacer()
            ZStack {
                Circle().fill(.white)
                if viewModel.isResolvingPlayback && !viewModel.pausedWhileLoading {
                    ProgressView().tint(.black).controlSize(.large)
                } else {
                    Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.black)
                        .contentTransition(.symbolEffect(.replace))
                        .offset(x: viewModel.isPlaying ? 0 : 2)
                }
            }
            .frame(width: 76, height: 76)
            .contentShape(Circle())
            .onTapGesture { viewModel.togglePlayback() }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("playPause")
            Spacer()
            transportButton("forward.fill", size: 30, label: "Next") {
                viewModel.playNext()
            }
            .accessibilityIdentifier("nextTrack")
            .disabled(!viewModel.hasNext && viewModel.repeatMode != .all)
            Spacer()
            transportButton("goforward.15", size: 24, label: "Forward 15 seconds") {
                viewModel.skip(by: 15)
            }
        }
    }

    private func transportButton(
        _ symbol: String,
        size: CGFloat,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 48, height: 48)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
    }

    private func controlBar(_ item: SearchItem) -> some View {
        HStack {
            toggleButton(
                "shuffle",
                isOn: viewModel.isShuffled,
                label: viewModel.isShuffled ? "Shuffle on" : "Shuffle off"
            ) {
                viewModel.toggleShuffle()
            }
            Spacer()
            toggleButton(
                viewModel.repeatMode == .one ? "repeat.1" : "repeat",
                isOn: viewModel.repeatMode != .off,
                label: viewModel.repeatMode.label
            ) {
                viewModel.cycleRepeatMode()
            }
            Spacer()
            AirPlayButton()
                .frame(width: 44, height: 44)
            Spacer()
            sleepTimerMenu
            Spacer()
            Button {
                isQueuePresented = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Up Next")
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    private func toggleButton(
        _ symbol: String,
        isOn: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3.weight(isOn ? .bold : .regular))
                .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.85))
                .frame(width: 40, height: 40)
                .background(isOn ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }

    private var sleepTimerActive: Bool {
        viewModel.sleepTimerEnd != nil || viewModel.stopsAtEndOfSong
    }

    private var sleepTimerMenu: some View {
        Menu {
            if let end = viewModel.sleepTimerEnd {
                Text("Pauses at \(end.formatted(date: .omitted, time: .shortened))")
            } else if viewModel.stopsAtEndOfSong {
                Text("Pauses at end of song")
            }
            ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") { viewModel.setSleepTimer(minutes: minutes) }
            }
            Button("End of Song") { viewModel.setSleepTimer(minutes: nil) }
            if sleepTimerActive {
                Divider()
                Button("Turn Off Timer", role: .destructive) { viewModel.cancelSleepTimer() }
            }
        } label: {
            Image(systemName: sleepTimerActive ? "moon.zzz.fill" : "moon.zzz")
                .font(.title3)
                .foregroundStyle(sleepTimerActive ? Color.yellow : Color.white.opacity(0.85))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(sleepTimerActive ? "Sleep timer on" : "Sleep timer")
    }
}

/// Mini player's progress line; observes only the clock so ticks don't redraw the bar.
private struct MiniProgressBar: View {
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        ProgressView(value: clock.duration > 0 ? min(1, max(0, clock.elapsed / clock.duration)) : 0)
            .progressViewStyle(.linear)
            .tint(.accentColor)
            .scaleEffect(x: 1, y: 0.6, anchor: .center)
    }
}

/// Position slider. Observes only the clock, so the rest of Now Playing (and its menus)
/// isn't redrawn on every tick. Holds the dragged value until the seek is issued.
private struct Scrubber: View {
    let viewModel: SearchViewModel
    @ObservedObject var clock: PlaybackClock
    @StateObject private var drag = ScrubDrag()

    /// Half the slider thumb's width: the thumb's centre never goes closer to the ends.
    private static let thumbInset: CGFloat = 14

    var body: some View {
        let known = clock.duration > 0
        let duration = max(clock.duration, 1)
        let position = known ? (drag.position ?? min(clock.elapsed, duration)) : 0
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { position },
                    // Touches go to the overlay below; this only runs for VoiceOver adjustments.
                    set: { viewModel.seek(to: $0) }
                ),
                in: 0...duration
            )
            .tint(.white)
            .allowsHitTesting(false)
            .overlay {
                // The whole bar, plus some room above and below, follows the finger. A plain
                // Slider only moves when the touch starts exactly on its small thumb, so a
                // first swipe elsewhere on the bar did nothing.
                GeometryReader { geo in
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    guard known else { return }
                                    drag.position = Self.value(at: value.location.x, width: geo.size.width, duration: duration)
                                }
                                .onEnded { value in
                                    guard known else { return }
                                    let target = Self.value(at: value.location.x, width: geo.size.width, duration: duration)
                                    // seek() shows the target at once, so the bar doesn't snap back.
                                    viewModel.seek(to: target)
                                    drag.position = nil
                                }
                        )
                }
                .padding(.vertical, -14)
            }
            .accessibilityIdentifier("scrubber")
            HStack {
                Text(SearchViewModel.formatPlaybackTime(known ? position : clock.elapsed))
                    .accessibilityIdentifier("elapsedTime")
                Spacer()
                Text(known ? "-" + SearchViewModel.formatPlaybackTime(max(0, duration - position)) : "--:--")
                    .accessibilityIdentifier("remainingTime")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(drag.position == nil ? 0.7 : 1))
        }
        .disabled(!known)
    }

    private static func value(at x: CGFloat, width: CGFloat, duration: Double) -> Double {
        let track = max(1, width - 2 * thumbInset)
        let fraction = min(1, max(0, (x - thumbInset) / track))
        return Double(fraction) * duration
    }
}

/// The scrubber's drag state: the position under the finger while dragging.
@MainActor
private final class ScrubDrag: ObservableObject {
    @Published var position: Double?
}

/// Up Next: the current song, then the queue with drag-to-reorder and swipe-to-remove.
private struct QueueSheet: View {
    @ObservedObject var viewModel: SearchViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isAddingSongs = false

    var body: some View {
        NavigationStack {
            List {
                if let current = viewModel.currentItem {
                    Section("Now Playing") {
                        SearchResultRow(item: current, showsDownloadButton: false, compact: true)
                    }
                }
                let start = (viewModel.queueIndex ?? 0) + 1
                Section {
                    if start < viewModel.queue.count {
                        // Rows are keyed by queue entry id, not position, so delete/move animate
                        // the right row; onMove/onDelete offsets are still relative to `start`.
                        ForEach(upcoming(from: start)) { entry in
                            // A tap gesture, not a Button: a List row Button could fire on a
                            // swipe that ends at the bottom of the list and jump unexpectedly.
                            SearchResultRow(item: entry.song, showsDownloadButton: false, compact: true)
                                .contentShape(Rectangle())
                                .onTapGesture { viewModel.jump(to: entry.index) }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { viewModel.jump(to: entry.index) }
                        }
                        .onMove { viewModel.moveUpcoming(fromOffsets: $0, toOffset: $1) }
                        .onDelete { offsets in
                            for offset in offsets.sorted(by: >) {
                                viewModel.removeFromQueue(at: offset + start)
                            }
                        }
                    } else {
                        Text("Nothing queued. Tap + to add songs.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text("Up Next")
                        Spacer()
                        if viewModel.isShuffled {
                            Label("Shuffled", systemImage: "shuffle").labelStyle(.titleAndIcon)
                        }
                    }
                }
            }
            .accessibilityIdentifier("queueList")
            .safeAreaInset(edge: .bottom, spacing: 0) { controls }
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if (viewModel.queueIndex ?? 0) + 1 < viewModel.queue.count {
                        Button("Clear", role: .destructive) { viewModel.clearUpNext() }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isAddingSongs = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Songs")
                    .accessibilityIdentifier("addSongs")
                    EditButton()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close Queue")
                    .accessibilityIdentifier("closeQueue")
                }
            }
        }
        .sheet(isPresented: $isAddingSongs) {
            AddSongsSheet(viewModel: viewModel)
        }
    }

    private var controls: some View {
        HStack {
            control("shuffle", label: viewModel.isShuffled ? "Shuffle on" : "Shuffle off", id: "queueShuffle") {
                viewModel.toggleShuffle()
            }
            .foregroundStyle(viewModel.isShuffled ? Color.accentColor : Color.secondary)
            Spacer()
            control("backward.fill", label: "Previous", id: "queuePrevious") { viewModel.playPrevious() }
            Spacer()
            control(viewModel.isPlaying ? "pause.fill" : "play.fill", size: 28,
                    label: viewModel.isPlaying ? "Pause" : "Play", id: "queuePlayPause") {
                viewModel.togglePlayback()
            }
            Spacer()
            control("forward.fill", label: "Next", id: "queueNext") { viewModel.playNext() }
                .disabled(!viewModel.hasNext && viewModel.repeatMode != .all)
            Spacer()
            control(viewModel.repeatMode == .one ? "repeat.1" : "repeat",
                    label: viewModel.repeatMode.label, id: "queueRepeat") {
                viewModel.cycleRepeatMode()
            }
            .foregroundStyle(viewModel.repeatMode == .off ? Color.secondary : Color.accentColor)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func control(
        _ symbol: String, size: CGFloat = 20, label: String, id: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private struct Entry: Identifiable {
        let id: UUID
        let index: Int
        let song: SearchItem
    }

    private func upcoming(from start: Int) -> [Entry] {
        let ids = viewModel.queueEntryIDs
        return viewModel.queue.indices.dropFirst(start).compactMap { index in
            ids.indices.contains(index) ? Entry(id: ids[index], index: index, song: viewModel.queue[index]) : nil
        }
    }
}

/// Scales a button down slightly while pressed.
private struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.85 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// System volume slider (controls the device volume, works with hardware buttons).
private struct VolumeControl: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
            SystemVolumeSlider()
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

private struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// AirPlay / Bluetooth output picker.
private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.85)
        view.activeTintColor = .systemPink
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

extension View {
    /// Long-press menu shared by every song list.
    func songContextMenu(_ item: SearchItem, viewModel: SearchViewModel) -> some View {
        modifier(SongContextMenu(item: item, viewModel: viewModel))
    }
}

/// Observes the library and downloads so the menu's Like / Download labels stay current
/// (reading them once left stale labels, so a second tap could undo the first).
private struct SongContextMenu: ViewModifier {
    let item: SearchItem
    let viewModel: SearchViewModel
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var isCreatingPlaylist = false

    func body(content: Content) -> some View {
        content.contextMenu {
            Button {
                viewModel.playNextInQueue(item)
            } label: {
                Label("Play Next", systemImage: "text.insert")
            }
            Button {
                viewModel.addToQueue(item)
            } label: {
                Label("Add to Queue", systemImage: "text.append")
            }
            Divider()
            Button {
                library.toggleLike(item)
            } label: {
                if library.isLiked(item.id) {
                    Label("Remove from Liked", systemImage: "heart.slash")
                } else {
                    Label("Like", systemImage: "heart")
                }
            }
            AddToPlaylistMenu(item: item) { isCreatingPlaylist = true }
            if downloads.isDownloaded(item.id) {
                Button(role: .destructive) {
                    downloads.delete(item.id)
                } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            } else if downloads.states[item.id] == nil {
                Button {
                    downloads.download(item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
            }
        }
        .newPlaylistAlert(isPresented: $isCreatingPlaylist, adding: item)
    }
}
