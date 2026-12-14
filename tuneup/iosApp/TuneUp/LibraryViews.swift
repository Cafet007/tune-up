import Shared
import SwiftUI

struct LibraryView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var playlists = PlaylistStore.shared
    @State private var section: Section = .liked
    @State private var confirmClearHistory = false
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
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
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
                    DownloadsListView { item in
                        viewModel.play(item, from: downloads.songs.map(\.searchItem))
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                if section == .recent && !library.recent.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") { confirmClearHistory = true }
                    }
                }
                if section != .downloads, !currentItems.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            viewModel.playShuffled(currentItems)
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                        }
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
                    SearchResultRow(item: item)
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

                Section("Storage") {
                    LabeledContent("Downloaded Songs", value: "\(downloads.songs.count)")
                    LabeledContent(
                        "Space Used",
                        value: ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file)
                    )
                    Button("Delete All Downloads", role: .destructive) {
                        confirmDeleteDownloads = true
                    }
                    .disabled(downloads.songs.isEmpty)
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
