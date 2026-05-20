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
                if viewModel.isLoading && !viewModel.items.isEmpty {
                    ProgressView()
                        .padding(12)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
                }
            }
            .sheet(isPresented: $viewModel.isPlaybackSheetPresented) {
                PlaybackResolveSheet(
                    item: viewModel.selectedPlaybackItem,
                    result: viewModel.playbackResult,
                    errorMessage: viewModel.playbackErrorMessage,
                    isResolving: viewModel.isResolvingPlayback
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
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct PlaybackResolveSheet: View {
    let item: SearchItem?
    let result: PlaybackResolveResult?
    let errorMessage: String?
    let isResolving: Bool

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
                        Label("Stream resolved", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)

                        PlaybackInfoRow(label: "Format", value: result.mimeType)
                        PlaybackInfoRow(label: "Bitrate", value: result.bitrateText)
                        PlaybackInfoRow(label: "Client", value: result.sourceClient)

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
    @Published var isResolvingPlayback: Bool = false
    @Published var isPlaybackSheetPresented: Bool = false

    private let searchService = SearchService()
    private let playbackService = PlaybackResolverService()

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
        isResolvingPlayback = true
        isPlaybackSheetPresented = true

        playbackService.resolve(
            videoId: item.id,
            onSuccess: { [weak self] result in
                Task { @MainActor in
                    self?.playbackResult = result
                    self?.isResolvingPlayback = false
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
