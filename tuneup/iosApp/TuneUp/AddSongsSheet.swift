import Shared
import SwiftUI

/// Adds songs to the queue without leaving Now Playing: pick from the library, or search it
/// and YouTube. Tapping a song adds it; the switch on top sets whether it plays next or last.
struct AddSongsSheet: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var playlists = PlaylistStore.shared
    @StateObject private var youTube = YouTubeSongSearch()
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var addsToEnd = false
    /// Songs added while the sheet is open, shown with a checkmark.
    @State private var added: Set<String> = []
    /// The last song added to play next; the following one goes after it.
    @State private var lastPlayNext: String?

    private static let maxRecent = 30

    var body: some View {
        NavigationStack {
            List {
                if trimmedQuery.isEmpty {
                    browseSections
                } else {
                    searchSections
                }
            }
            .listStyle(.plain)
            .accessibilityIdentifier("addSongsList")
            .navigationTitle("Add Songs")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Library and YouTube")
            .onSubmit(of: .search) { youTube.search(trimmedQuery) }
            .onChange(of: query) { youTube.clear() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // Outside the stack, so it stays while browsing into a playlist.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Picker("Add songs", selection: $addsToEnd) {
                Text("Play Next").tag(false)
                Text("Add to End").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Browse

    @ViewBuilder
    private var browseSections: some View {
        let liked = library.liked.map(\.searchItem)
        let saved = downloads.songs.map(\.searchItem)
        let lists = playlists.playlists.filter { !$0.songs.isEmpty }
        if !liked.isEmpty || !saved.isEmpty || !lists.isEmpty {
            Section("Library") {
                if !liked.isEmpty { listLink("Liked", symbol: "heart.fill", items: liked) }
                if !saved.isEmpty { listLink("Downloads", symbol: "arrow.down.circle.fill", items: saved) }
                ForEach(lists) { listLink($0.name, symbol: "music.note.list", items: $0.items) }
            }
        }
        if library.recent.isEmpty {
            Text("Search for a song to add it to the queue.")
                .foregroundStyle(.secondary)
        } else {
            Section("Recently Played") {
                songRows(library.recent.prefix(Self.maxRecent).map(\.searchItem))
            }
        }
    }

    private func listLink(_ title: String, symbol: String, items: [SearchItem]) -> some View {
        NavigationLink {
            List { songRows(items) }
                .listStyle(.plain)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            LabeledContent {
                Text("\(items.count)")
            } label: {
                Label(title, systemImage: symbol).lineLimit(1)
            }
        }
    }

    // MARK: Search

    @ViewBuilder
    private var searchSections: some View {
        let matches = libraryMatches
        if !matches.isEmpty {
            Section("Library") { songRows(matches) }
        }
        Section("YouTube") {
            switch youTube.state {
            case .idle:
                Button {
                    youTube.search(trimmedQuery)
                } label: {
                    Label("Search YouTube for \u{201C}\(trimmedQuery)\u{201D}", systemImage: "magnifyingglass")
                }
                .accessibilityIdentifier("searchYouTube")
            case .loading:
                ProgressView().frame(maxWidth: .infinity)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("Try Again") { youTube.search(trimmedQuery) }
            case .results(let items):
                if items.isEmpty {
                    Text("No results").foregroundStyle(.secondary)
                } else {
                    songRows(items)
                }
            }
        }
    }

    /// Saved songs whose title or artist contains every word of the query.
    private var libraryMatches: [SearchItem] {
        let words = trimmedQuery.split(separator: " ")
        let all = library.liked.map(\.searchItem) + downloads.songs.map(\.searchItem)
            + playlists.playlists.flatMap(\.items) + library.recent.map(\.searchItem)
        var seen = Set<String>()
        return all.filter { item in
            let text = "\(item.title) \(item.artists)"
            return words.allSatisfy { text.localizedStandardContains($0) } && seen.insert(item.id).inserted
        }
    }

    // MARK: Rows

    private func songRows(_ items: [SearchItem]) -> some View {
        ForEach(items, id: \.id) { item in
            Button {
                add(item)
            } label: {
                HStack {
                    SearchResultRow(item: item, showsDownloadButton: false, compact: true)
                    Image(systemName: added.contains(item.id) ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3)
                        .foregroundStyle(added.contains(item.id) ? Color.green : Color.accentColor)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityLabel(added.contains(item.id) ? "Added" : "Add")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func add(_ item: SearchItem) {
        viewModel.insertUpcoming([item], atEnd: addsToEnd, after: lastPlayNext)
        if !addsToEnd { lastPlayNext = item.id }
        withAnimation { _ = added.insert(item.id) }
    }
}

/// A YouTube search of its own, so it doesn't replace the Search tab's results.
@MainActor
private final class YouTubeSongSearch: ObservableObject {
    enum State {
        case idle, loading
        case failed(String)
        case results([SearchItem])
    }

    @Published private(set) var state: State = .idle
    private let service = SearchService()
    private var generation = 0

    func search(_ query: String) {
        guard !query.isEmpty else { return }
        generation += 1
        let current = generation
        state = .loading
        service.search(
            query: query,
            onSuccess: { [weak self] result in
                Task { @MainActor in
                    guard let self, current == self.generation else { return }
                    self.state = .results(result.items)
                }
            },
            onFailure: { [weak self] message in
                Task { @MainActor in
                    guard let self, current == self.generation else { return }
                    self.state = .failed(message)
                }
            }
        )
    }

    func clear() {
        generation += 1
        state = .idle
    }

    deinit { service.close() }
}
