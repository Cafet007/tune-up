import Shared
import SwiftUI

/// Compact player pinned above the tab bar. Tap to open Now Playing.
struct MiniPlayerBar: View {
    @ObservedObject var viewModel: SearchViewModel

    var body: some View {
        if let item = viewModel.selectedPlaybackItem {
            VStack(spacing: 0) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(.primary)
                    .scaleEffect(x: 1, y: 0.6, anchor: .center)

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

                    if viewModel.isResolvingPlayback {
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
                    .disabled(!viewModel.hasNext)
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

    private var progress: Double {
        guard viewModel.durationSeconds > 0 else { return 0 }
        return min(1, max(0, viewModel.elapsedSeconds / viewModel.durationSeconds))
    }

    private func statusLine(for item: SearchItem) -> String {
        if viewModel.isResolvingPlayback { return "Loading…" }
        if viewModel.playbackErrorMessage != nil || viewModel.playerErrorMessage != nil { return "Couldn't play" }
        return item.artists.isEmpty ? (viewModel.isPlaying ? "Playing" : "Paused") : item.artists
    }
}

/// Full-screen player: artwork, scrubber, transport, like/download, and the queue.
struct NowPlayingView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var library = LibraryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrubPosition: Double?

    var body: some View {
        NavigationStack {
            List {
                if let item = viewModel.selectedPlaybackItem {
                    Section {
                        header(item)
                        scrubber
                        transport
                        actions(item)
                    }
                    .listRowSeparator(.hidden)

                    if let message = viewModel.playbackErrorMessage ?? viewModel.playerErrorMessage {
                        Section {
                            Label(message, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }

                    upNext

                    Section {
                        DisclosureGroup("Stream info") {
                            streamInfo
                        }
                    }
                } else {
                    ContentUnavailableView("Nothing Playing", systemImage: "music.note")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func header(_ item: SearchItem) -> some View {
        VStack(spacing: 14) {
            ArtworkView(urlString: item.thumbnailUrl, size: 260)
                .shadow(radius: 12, y: 6)
            VStack(spacing: 4) {
                Text(item.title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if !item.artists.isEmpty {
                    Text(item.artists)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private var scrubber: some View {
        let duration = max(viewModel.durationSeconds, 1)
        let position = scrubPosition ?? min(viewModel.elapsedSeconds, duration)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { position },
                    set: { scrubPosition = $0 }
                ),
                in: 0...duration,
                onEditingChanged: { editing in
                    if !editing, let target = scrubPosition {
                        viewModel.seek(to: target)
                        scrubPosition = nil
                    }
                }
            )
            HStack {
                Text(SearchViewModel.formatPlaybackTime(position))
                Spacer()
                Text("-" + SearchViewModel.formatPlaybackTime(max(0, duration - position)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .disabled(viewModel.durationSeconds <= 0)
    }

    private var transport: some View {
        HStack(spacing: 44) {
            Button {
                viewModel.playPrevious()
            } label: {
                Image(systemName: "backward.fill").font(.title)
            }
            .accessibilityLabel("Previous")

            Group {
                if viewModel.isResolvingPlayback {
                    ProgressView().controlSize(.large)
                } else {
                    Button {
                        viewModel.togglePlayback()
                    } label: {
                        Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 64))
                    }
                    .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")
                }
            }
            .frame(width: 72, height: 72)

            Button {
                viewModel.playNext()
            } label: {
                Image(systemName: "forward.fill").font(.title)
            }
            .disabled(!viewModel.hasNext)
            .accessibilityLabel("Next")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func actions(_ item: SearchItem) -> some View {
        HStack {
            Button {
                library.toggleLike(item)
            } label: {
                Image(systemName: library.isLiked(item.id) ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(library.isLiked(item.id) ? .pink : .primary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(library.isLiked(item.id) ? "Unlike" : "Like")

            Spacer()

            DownloadButton(item: item)
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private var upNext: some View {
        let start = (viewModel.queueIndex ?? 0) + 1
        if start < viewModel.queue.count {
            Section("Up Next") {
                ForEach(Array(viewModel.queue.enumerated().dropFirst(start)), id: \.offset) { index, song in
                    Button {
                        viewModel.jump(to: index)
                    } label: {
                        SearchResultRow(item: song, showsDownloadButton: false, compact: true)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) {
                            viewModel.removeFromQueue(at: index)
                        } label: {
                            Label("Remove", systemImage: "minus.circle")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var streamInfo: some View {
        if let result = viewModel.playbackResult {
            PlaybackInfoRow(label: "Format", value: result.mimeType)
            PlaybackInfoRow(label: "Source", value: result.sourceClient)
            PlaybackInfoRow(label: "Player", value: viewModel.playerStatusText ?? "—")
        } else {
            PlaybackInfoRow(label: "Player", value: viewModel.playerStatusText ?? "Not loaded")
        }
    }
}

extension View {
    /// Long-press menu shared by every song list.
    func songContextMenu(_ item: SearchItem, viewModel: SearchViewModel) -> some View {
        contextMenu {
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
                LibraryStore.shared.toggleLike(item)
            } label: {
                if LibraryStore.shared.isLiked(item.id) {
                    Label("Remove from Liked", systemImage: "heart.slash")
                } else {
                    Label("Like", systemImage: "heart")
                }
            }
            if DownloadManager.shared.isDownloaded(item.id) {
                Button(role: .destructive) {
                    DownloadManager.shared.delete(item.id)
                } label: {
                    Label("Remove Download", systemImage: "trash")
                }
            } else {
                Button {
                    DownloadManager.shared.download(item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
            }
        }
    }
}
