import Shared
import SwiftUI
import UIKit

// MARK: - Playlists list (Library → Playlists)

struct PlaylistsListView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var store = PlaylistStore.shared
    @State private var isCreating = false
    @State private var isImporting = false
    @State private var opened: UUID?
    @State private var pendingDelete: Playlist?

    var body: some View {
        Group {
            if store.playlists.isEmpty {
                ContentUnavailableView {
                    Label("No Playlists", systemImage: "music.note.list")
                } description: {
                    Text("Create a playlist, or import one from a YouTube link.")
                } actions: {
                    Button("New Playlist") { isCreating = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("emptyNewPlaylist")
                    Button("Import from YouTube…") { isImporting = true }
                        .accessibilityIdentifier("emptyImportPlaylist")
                }
            } else {
                List {
                    ForEach(store.playlists) { playlist in
                        NavigationLink(value: playlist.id) {
                            PlaylistRow(playlist: playlist)
                        }
                        .contextMenu {
                            Button {
                                play(playlist, shuffled: false)
                            } label: {
                                Label("Play", systemImage: "play.fill")
                            }
                            Button {
                                play(playlist, shuffled: true)
                            } label: {
                                Label("Shuffle", systemImage: "shuffle")
                            }
                            Divider()
                            Button(role: .destructive) {
                                pendingDelete = playlist
                            } label: {
                                Label("Delete Playlist", systemImage: "trash")
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                pendingDelete = playlist
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .accessibilityIdentifier("playlistsList")
            }
        }
        .navigationDestination(for: UUID.self) { id in
            PlaylistDetailView(playlistID: id, viewModel: viewModel)
        }
        .navigationDestination(item: $opened) { id in
            PlaylistDetailView(playlistID: id, viewModel: viewModel)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        isCreating = true
                    } label: {
                        Label("New Playlist", systemImage: "music.note.list")
                    }
                    Button {
                        isImporting = true
                    } label: {
                        Label("Import from YouTube…", systemImage: "link")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Playlist")
            }
        }
        .playlistNameAlert(
            "New Playlist",
            isPresented: $isCreating,
            placeholder: store.defaultName(),
            actionTitle: "Create"
        ) { name in
            opened = store.create(name: name).id
        }
        .sheet(isPresented: $isImporting) {
            ImportPlaylistSheet { playlist in
                opened = playlist.id
            }
        }
        .confirmationDialog(
            "Delete \u{201C}\(pendingDelete?.name ?? "")\u{201D}?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Playlist", role: .destructive) {
                if let id = pendingDelete?.id { store.delete(id) }
                pendingDelete = nil
            }
        }
        .task(id: store.revealRequest) {
            if let id = store.revealRequest {
                opened = id
                store.revealRequest = nil
            }
        }
    }

    private func play(_ playlist: Playlist, shuffled: Bool) {
        let items = shuffled ? playlist.items.shuffled() : playlist.items
        if let first = items.first { viewModel.play(first, from: items) }
    }
}

private struct PlaylistRow: View {
    let playlist: Playlist

    var body: some View {
        HStack(spacing: 12) {
            PlaylistArtwork(songs: playlist.songs, size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.headline)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    if playlist.source != nil {
                        Image(systemName: "play.rectangle.fill")
                            .accessibilityLabel("From YouTube")
                    }
                    Text(playlist.songs.count == 1 ? "1 song" : "\(playlist.songs.count) songs")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

/// The first song's artwork, or a 2×2 mosaic once there are four songs.
struct PlaylistArtwork: View {
    let songs: [SongRecord]
    var size: CGFloat = 56

    var body: some View {
        let urls = Array(songs.compactMap(\.thumbnailUrl).prefix(4))
        Group {
            if urls.count == 4 {
                let tile = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) { image(urls[0], tile); image(urls[1], tile) }
                    HStack(spacing: 0) { image(urls[2], tile); image(urls[3], tile) }
                }
            } else if let first = urls.first {
                image(first, size)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.7), Color.accentColor.opacity(0.35)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note.list")
                        .font(.system(size: size * 0.38, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 16 : 8, style: .continuous))
        .accessibilityHidden(true)
    }

    private func image(_ urlString: String, _ side: CGFloat) -> some View {
        AsyncImage(url: URL(string: urlString)) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Rectangle().fill(.quaternary)
        }
        .frame(width: side, height: side)
        .clipped()
    }
}

// MARK: - Playlist detail

struct PlaylistDetailView: View {
    let playlistID: UUID
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject private var store = PlaylistStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isRenaming = false
    @State private var confirmDelete = false
    @State private var isRefreshing = false
    @State private var refreshError: String?

    var body: some View {
        if let playlist = store.playlist(playlistID) {
            content(playlist)
        } else {
            ContentUnavailableView("Playlist Deleted", systemImage: "music.note.list")
        }
    }

    private func content(_ playlist: Playlist) -> some View {
        let items = playlist.items
        return List {
            header(playlist)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))

            if items.isEmpty {
                Text("No songs yet. Long-press any song and choose Add to Playlist.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(items, id: \.id) { item in
                    Button {
                        viewModel.play(item, from: items)
                    } label: {
                        SearchResultRow(item: item, isCurrent: viewModel.selectedPlaybackItem?.id == item.id)
                    }
                    .buttonStyle(.plain)
                    .songContextMenu(item, viewModel: viewModel)
                }
                .onMove { store.move(fromOffsets: $0, toOffset: $1, in: playlistID) }
                .onDelete { store.remove(atOffsets: $0, from: playlistID) }
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("playlistSongs")
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !items.isEmpty {
                    EditButton()
                }
                Menu {
                    Button {
                        isRenaming = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    if playlist.source != nil {
                        Button {
                            refresh(playlist)
                        } label: {
                            Label("Refresh from YouTube", systemImage: "arrow.clockwise")
                        }
                        .disabled(isRefreshing)
                        if let url = playlist.sourceURL {
                            Link(destination: url) {
                                Label("Open on YouTube", systemImage: "arrow.up.forward.app")
                            }
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete Playlist", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Playlist Options")
            }
        }
        .overlay(alignment: .bottom) {
            if isRefreshing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Refreshing…").font(.subheadline)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 12)
            }
        }
        .playlistNameAlert(
            "Rename Playlist",
            isPresented: $isRenaming,
            initialName: playlist.name,
            actionTitle: "Save"
        ) { name in
            store.rename(playlistID, to: name)
        }
        .confirmationDialog("Delete \u{201C}\(playlist.name)\u{201D}?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                dismiss()
                store.delete(playlistID)
            }
        }
        .alert(
            "Couldn't Refresh",
            isPresented: Binding(get: { refreshError != nil }, set: { if !$0 { refreshError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(refreshError ?? "")
        }
    }

    private func header(_ playlist: Playlist) -> some View {
        VStack(spacing: 10) {
            PlaylistArtwork(songs: playlist.songs, size: 200)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .padding(.bottom, 4)
            Text(playlist.name)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .accessibilityIdentifier("playlistTitle")
            Text(summary(playlist))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let source = playlist.source {
                HStack(spacing: 4) {
                    Image(systemName: "play.rectangle.fill")
                    Text(source.isMix ? "YouTube Mix" : (source.author.map { "YouTube · \($0)" } ?? "YouTube"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            HStack(spacing: 12) {
                Button {
                    play(playlist, shuffled: false)
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("playlistPlay")
                Button {
                    play(playlist, shuffled: true)
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("playlistShuffle")
            }
            .font(.headline)
            .controlSize(.large)
            .disabled(playlist.songs.isEmpty)
            .padding(.top, 6)

            if !playlist.songs.isEmpty {
                PlaylistDownloadButton(items: playlist.items)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func summary(_ playlist: Playlist) -> String {
        let count = playlist.songs.count == 1 ? "1 song" : "\(playlist.songs.count) songs"
        let seconds = playlist.songs.compactMap { SearchViewModel.parseDurationSeconds($0.duration) }.reduce(0, +)
        guard seconds >= 60 else { return count }
        let minutes = Int(seconds / 60)
        let length = minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
        return "\(count) · \(length)"
    }

    private func play(_ playlist: Playlist, shuffled: Bool) {
        if shuffled {
            // Turns on shuffle mode too, so Now Playing's shuffle button matches.
            viewModel.playShuffled(playlist.items)
        } else if let first = playlist.items.first {
            viewModel.play(first, from: playlist.items)
        }
    }

    private func refresh(_ playlist: Playlist) {
        guard let url = playlist.sourceURL else { return }
        isRefreshing = true
        Task {
            do {
                let remote = try await PlaylistImporter.fetch(url.absoluteString)
                store.refresh(playlistID, from: remote)
            } catch {
                refreshError = error.localizedDescription
            }
            isRefreshing = false
        }
    }
}

/// Downloads the playlist's missing songs. Songs already saved (from any playlist, search or
/// the library) or already downloading are skipped, so only what's missing is fetched.
private struct PlaylistDownloadButton: View {
    let items: [SearchItem]
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        let ids = Array(Set(items.map(\.id)))
        let saved = Set(downloads.songs.map(\.id))
        let total = ids.count
        let done = ids.filter { saved.contains($0) }.count
        let active = ids.filter { !saved.contains($0) && downloads.isInProgress($0) }
        let failed = ids.filter { id in
            if case .failed = downloads.states[id] { return true }
            return false
        }.count

        Group {
            if done == total {
                Label("Downloaded", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .accessibilityIdentifier("playlistDownloaded")
            } else if !active.isEmpty {
                Button {
                    for id in active { downloads.cancel(id) }
                } label: {
                    VStack(spacing: 6) {
                        HStack {
                            Text("Downloading \(done) of \(total)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("Stop")
                                .font(.subheadline)
                                .foregroundStyle(.red)
                        }
                        ProgressView(value: progress(ids: ids, saved: saved), total: Double(total))
                            .tint(.accentColor)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("playlistDownloading")
                .accessibilityLabel("Downloading \(done) of \(total). Stop")
            } else {
                Button {
                    downloads.downloadAll(items)
                } label: {
                    Label(
                        failed > 0
                            ? "Retry \(total - done) Downloads"
                            : (done == 0 ? "Download All · \(total) songs" : "Download \(total - done) Remaining"),
                        systemImage: "arrow.down.circle"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("playlistDownloadAll")
            }
        }
        .padding(.top, 2)
    }

    /// Finished songs count fully, in-flight ones by their own progress.
    private func progress(ids: [String], saved: Set<String>) -> Double {
        ids.reduce(0) { sum, id in
            if saved.contains(id) { return sum + 1 }
            if case .downloading(let value) = downloads.states[id] { return sum + value }
            return sum
        }
    }
}

// MARK: - Import from YouTube

struct ImportPlaylistSheet: View {
    var onImported: (Playlist) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @FocusState private var isFieldFocused: Bool

    private var isValid: Bool { PlaylistImporter.isPlaylistLink(link) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("youtube.com/playlist?list=…", text: $link, axis: .vertical)
                        .lineLimit(1...4)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isFieldFocused)
                        .submitLabel(.go)
                        .onSubmit(startImport)
                        .disabled(isLoading)
                        .accessibilityIdentifier("playlistLinkField")
                    PasteButton(payloadType: String.self) { strings in
                        if let text = strings.first {
                            link = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            errorMessage = nil
                        }
                    }
                    .disabled(isLoading)
                } header: {
                    Text("Playlist Link")
                } footer: {
                    Text("Paste a link to a YouTube or YouTube Music playlist or Mix. The songs are saved as a playlist in your library.")
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading playlist…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("importError")
                    }
                } else if !link.isEmpty && !isValid {
                    Section {
                        Label("That doesn't look like a YouTube playlist link.", systemImage: "questionmark.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Import from YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import", action: startImport)
                        .disabled(!isValid || isLoading)
                        .accessibilityIdentifier("importPlaylistButton")
                }
            }
            .onAppear(perform: prefillFromClipboard)
            .interactiveDismissDisabled(isLoading)
        }
        .presentationDetents([.medium, .large])
    }

    private func startImport() {
        guard isValid, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        isFieldFocused = false
        let text = link
        Task {
            do {
                let remote = try await PlaylistImporter.fetch(text)
                let playlist = PlaylistStore.shared.importPlaylist(remote)
                isLoading = false
                dismiss()
                onImported(playlist)
            } catch {
                isLoading = false
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Pre-fills the field if the clipboard holds a YouTube playlist link. Only reads the
    /// clipboard (which may show the system paste prompt) when it looks like a URL.
    private func prefillFromClipboard() {
        guard link.isEmpty else { return }
        let pasteboard = UIPasteboard.general
        guard pasteboard.hasStrings || pasteboard.hasURLs else {
            isFieldFocused = true
            return
        }
        pasteboard.detectPatterns(for: [\.probableWebURL]) { result in
            guard case .success(let patterns) = result, patterns.contains(\.probableWebURL) else {
                Task { @MainActor in isFieldFocused = true }
                return
            }
            Task { @MainActor in
                let text = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if link.isEmpty, PlaylistImporter.isPlaylistLink(text) {
                    link = text
                } else {
                    isFieldFocused = true
                }
            }
        }
    }
}

// MARK: - Add to Playlist

/// "Add to Playlist" submenu for song menus. `onNewPlaylist` should present
/// `newPlaylistAlert(isPresented:adding:)`.
struct AddToPlaylistMenu: View {
    let item: SearchItem
    var onNewPlaylist: () -> Void
    @ObservedObject private var store = PlaylistStore.shared

    var body: some View {
        Menu {
            Button {
                onNewPlaylist()
            } label: {
                Label("New Playlist…", systemImage: "plus")
            }
            if !store.playlists.isEmpty {
                Divider()
            }
            ForEach(store.playlists) { playlist in
                let added = playlist.songs.contains { $0.id == item.id }
                Button {
                    store.add(item, to: playlist.id)
                } label: {
                    if added {
                        Label(playlist.name, systemImage: "checkmark")
                    } else {
                        Text(playlist.name)
                    }
                }
                .disabled(added)
            }
        } label: {
            Label("Add to Playlist", systemImage: "text.badge.plus")
        }
    }
}

extension View {
    /// Alert asking for a new playlist's name; creates it with `item` as its first song.
    func newPlaylistAlert(isPresented: Binding<Bool>, adding item: SearchItem?) -> some View {
        playlistNameAlert(
            "New Playlist",
            isPresented: isPresented,
            placeholder: PlaylistStore.shared.defaultName(),
            actionTitle: "Create"
        ) { name in
            PlaylistStore.shared.create(name: name, songs: item.map { [$0] } ?? [])
        }
    }

    func playlistNameAlert(
        _ title: String,
        isPresented: Binding<Bool>,
        initialName: String = "",
        placeholder: String = "Playlist name",
        actionTitle: String,
        onSave: @escaping (String) -> Void
    ) -> some View {
        modifier(PlaylistNameAlert(
            title: title,
            isPresented: isPresented,
            initialName: initialName,
            placeholder: placeholder,
            actionTitle: actionTitle,
            onSave: onSave
        ))
    }
}

private struct PlaylistNameAlert: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let initialName: String
    let placeholder: String
    let actionTitle: String
    let onSave: (String) -> Void
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: $isPresented) {
                TextField(placeholder, text: $name)
                    .accessibilityIdentifier("playlistNameField")
                Button("Cancel", role: .cancel) {}
                Button(actionTitle) { onSave(name) }
            }
            .onChange(of: isPresented) { _, presented in
                if presented { name = initialName }
            }
    }
}
