import Shared
import SwiftUI

struct LibraryView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var playlists = PlaylistStore.shared
    @State private var section: Section = .liked
    @State private var confirmClearHistory = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Recent's row order, frozen while the list is on screen. Playing a song moves it to the
    /// top of history; re-sorting right away would shift rows under the user's finger. The
    /// order refreshes when the tab or section is reopened, or on pull-to-refresh.
    @State private var recentOrder: [String]?

    enum Section: String, CaseIterable, Identifiable {
        case liked = "Liked"
        case playlists = "Playlists"
        case recent = "Recent"
        case downloads = "Downloads"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Side by side in landscape, where height is short.
                let layout = verticalSizeClass == .compact
                    ? AnyLayout(HStackLayout(spacing: 16))
                    : AnyLayout(VStackLayout(spacing: 12))
                layout {
                    Picker("Section", selection: $section) {
                        ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if !currentItems.isEmpty {
                        SongListControls(items: currentItems, viewModel: viewModel, identifier: "library")
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)

                switch section {
                case .liked:
                    songList(
                        library.liked.map(\.searchItem),
                        empty: ("No Liked Songs", "heart", "Tap ♥ in Now Playing or long-press a song to like it."),
                        onDelete: { item in library.toggleLike(item) },
                        deleteLabel: "Unlike"
                    )
                case .playlists:
                    PlaylistsListView(viewModel: viewModel)
                case .recent:
                    songList(
                        recentItems,
                        empty: ("No History", "clock", "Songs you play will show up here."),
                        onDelete: { item in library.removeFromHistory(item.id) },
                        deleteLabel: "Remove"
                    )
                    .refreshable { refreshRecentOrder() }
                case .downloads:
                    DownloadsListView(viewModel: viewModel)
                }
            }
            .navigationTitle("Library")
            .toolbar {
                if section == .recent && !library.recent.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") { confirmClearHistory = true }
                    }
                }
            }
            .confirmationDialog("Clear listening history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { library.clearHistory() }
            }
            .onChange(of: playlists.revealRequest) { _, id in
                if id != nil { section = .playlists }
            }
            .onAppear { refreshRecentOrder() }
            .onChange(of: section) { refreshRecentOrder() }
        }
    }

    private func refreshRecentOrder() {
        recentOrder = library.recent.map(\.id)
    }

    /// History in `recentOrder`; removals show at once, songs not in the snapshot go on top.
    private var recentItems: [SearchItem] {
        guard let recentOrder else { return library.recent.map(\.searchItem) }
        let rank = Dictionary(recentOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let added = library.recent.filter { rank[$0.id] == nil }
        let known = library.recent.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return (added + known).map(\.searchItem)
    }

    private var currentItems: [SearchItem] {
        switch section {
        case .liked: return library.liked.map(\.searchItem)
        case .playlists: return []
        case .recent: return recentItems
        case .downloads: return downloads.songs.map(\.searchItem)
        }
    }

    @ViewBuilder
    private func songList(
        _ items: [SearchItem],
        empty: (title: String, icon: String, message: String),
        onDelete: @escaping (SearchItem) -> Void,
        deleteLabel: String
    ) -> some View {
        if items.isEmpty {
            ContentUnavailableView(empty.title, systemImage: empty.icon, description: Text(empty.message))
        } else {
            List(items, id: \.id) { item in
                Button {
                    viewModel.play(item, from: items)
                } label: {
                    SearchResultRow(item: item, isCurrent: viewModel.selectedPlaybackItem?.id == item.id)
                }
                .buttonStyle(.plain)
                .songContextMenu(item, viewModel: viewModel)
                .swipeActions {
                    Button(role: .destructive) {
                        onDelete(item)
                    } label: {
                        Label(deleteLabel, systemImage: "trash")
                    }
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("libraryList")
        }
    }
}

/// Play, Shuffle and a menu of actions for a whole list of songs. Used by every Library
/// section and by playlists.
struct SongListControls: View {
    let items: [SearchItem]
    let viewModel: SearchViewModel
    /// Prefix for accessibility identifiers.
    let identifier: String
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        HStack(spacing: 12) {
            Button {
                viewModel.playInOrder(items)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("\(identifier)Play")
            Button {
                viewModel.playShuffled(items)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("\(identifier)Shuffle")
            Menu {
                Section(Self.summary(items)) {
                    Button {
                        viewModel.insertUpcoming(items, atEnd: false)
                    } label: {
                        Label("Play Next", systemImage: "text.insert")
                    }
                    Button {
                        viewModel.insertUpcoming(items, atEnd: true)
                    } label: {
                        Label("Add to Queue", systemImage: "text.append")
                    }
                    let missing = items.filter { !downloads.isDownloaded($0.id) && !downloads.isInProgress($0.id) }
                    if !missing.isEmpty {
                        Button {
                            downloads.downloadAll(missing)
                        } label: {
                            Label(missing.count == items.count ? "Download All" : "Download \(missing.count) Remaining",
                                  systemImage: "arrow.down.circle")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(height: 22)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("More Actions")
            .accessibilityIdentifier("\(identifier)More")
        }
        .font(.headline)
        .disabled(items.isEmpty)
    }

    /// For example "12 songs · 45 min".
    static func summary(_ items: [SearchItem]) -> String {
        let count = items.count == 1 ? "1 song" : "\(items.count) songs"
        let seconds = items.compactMap { SearchViewModel.parseDurationSeconds($0.duration) }.reduce(0, +)
        guard seconds >= 60 else { return count }
        let minutes = Int(seconds / 60)
        let length = minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
        return "\(count) · \(length)"
    }
}

struct SettingsView: View {
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @AppStorage(AppSettings.streamQualityKey) private var streamQuality = AppSettings.StreamQuality.high.rawValue
    @State private var confirmDeleteDownloads = false
    @State private var confirmClearHistory = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Streaming Quality", selection: $streamQuality) {
                        ForEach(AppSettings.StreamQuality.allCases) { quality in
                            Text(quality.label).tag(quality.rawValue)
                        }
                    }
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Applies from the next song. Downloads are always saved at 128 kbps.")
                }

                Section {
                    LabeledContent("Downloaded Songs", value: "\(downloads.songs.count)")
                    LabeledContent(
                        "Space Used",
                        value: ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file)
                    )
                    Button("Delete All Downloads", role: .destructive) {
                        confirmDeleteDownloads = true
                    }
                    .disabled(downloads.songs.isEmpty)
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Find your songs in the Files app: On My \(UIDevice.current.model) → TuneUp. Deleting a song there also removes it here.")
                }

                Section("History") {
                    LabeledContent("Recently Played", value: "\(library.recent.count)")
                    Button("Clear Listening History", role: .destructive) {
                        confirmClearHistory = true
                    }
                    .disabled(library.recent.isEmpty)
                }

                Section("About") {
                    LabeledContent("Version", value: Self.versionString)
                    LabeledContent("Source", value: "YouTube")
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Delete all downloaded songs?", isPresented: $confirmDeleteDownloads, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) {
                    for song in downloads.songs { downloads.delete(song.id) }
                }
            }
            .confirmationDialog("Clear listening history?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { library.clearHistory() }
            }
        }
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
