import CarPlay
import Combine
import MediaPlayer
import Shared
import UIKit

/// CarPlay entry point, declared in Info.plist under `CPTemplateApplicationSceneSessionRoleApplication`.
/// The phone UI and CarPlay share `SearchViewModel.shared`, so playback started on either
/// side shows up on both.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var coordinator: CarPlayCoordinator?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        NSLog("[TuneUpCarPlay] connected")
        let coordinator = CarPlayCoordinator(interfaceController: interfaceController, viewModel: .shared)
        self.coordinator = coordinator
        coordinator.start()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        NSLog("[TuneUpCarPlay] disconnected")
        coordinator?.stop()
        coordinator = nil
    }
}

/// Builds and updates the CarPlay templates: a tab bar with Library (Liked, Recently Played,
/// Downloads) and Up Next, plus the shared Now Playing template with shuffle and repeat.
@MainActor
private final class CarPlayCoordinator: NSObject, CPNowPlayingTemplateObserver {
    private enum Source: CaseIterable {
        case liked, recent, downloads

        var title: String {
            switch self {
            case .liked: return "Liked Songs"
            case .recent: return "Recently Played"
            case .downloads: return "Downloads"
            }
        }

        var symbol: String {
            switch self {
            case .liked: return "heart.fill"
            case .recent: return "clock"
            case .downloads: return "arrow.down.circle"
            }
        }

        var emptyText: String {
            switch self {
            case .liked: return "No liked songs yet"
            case .recent: return "Nothing played yet"
            case .downloads: return "No downloads yet"
            }
        }
    }

    private let interfaceController: CPInterfaceController
    private let viewModel: SearchViewModel
    private let library = LibraryStore.shared
    private let downloads = DownloadManager.shared
    private let artwork: CarPlayArtworkLoader

    private let libraryTemplate: CPListTemplate
    private let queueTemplate: CPListTemplate
    /// Song lists pushed from the Library tab, created on first use and kept up to date.
    private var songTemplates: [Source: CPListTemplate] = [:]
    /// Up Next pushed from the Now Playing screen (a template can't be in the tab bar and pushed at once).
    private var upNextTemplate: CPListTemplate?
    /// Last content shown per template, so unchanged lists aren't rebuilt.
    private var signatures: [ObjectIdentifier: [String]] = [:]
    private var cancellables = Set<AnyCancellable>()

    private lazy var shuffleButton = CPNowPlayingShuffleButton { [weak self] _ in
        self?.viewModel.toggleShuffle()
    }
    private lazy var repeatButton = CPNowPlayingRepeatButton { [weak self] _ in
        self?.viewModel.cycleRepeatMode()
    }

    init(interfaceController: CPInterfaceController, viewModel: SearchViewModel) {
        self.interfaceController = interfaceController
        self.viewModel = viewModel
        artwork = CarPlayArtworkLoader(scale: interfaceController.carTraitCollection.displayScale)

        libraryTemplate = CPListTemplate(title: "Library", sections: [])
        libraryTemplate.tabTitle = "Library"
        libraryTemplate.tabImage = UIImage(systemName: "music.note.list")

        queueTemplate = CPListTemplate(title: "Up Next", sections: [])
        queueTemplate.tabTitle = "Up Next"
        queueTemplate.tabImage = UIImage(systemName: "list.bullet")
        super.init()
        configureQueueTemplate(queueTemplate)
    }

    func start() {
        let tabBar = CPTabBarTemplate(templates: [libraryTemplate, queueTemplate])
        interfaceController.setRootTemplate(tabBar, animated: false) { success, error in
            NSLog("[TuneUpCarPlay] root template set success=\(success) error=\(error?.localizedDescription ?? "nil")")
        }

        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.add(self)
        nowPlaying.upNextTitle = "Up Next"
        nowPlaying.updateNowPlayingButtons([shuffleButton, repeatButton])
        if #available(iOS 27.0, *) {
            nowPlaying.allowsMiniPlayer = true
        }
        viewModel.prepareForCarPlay()

        refreshLists()
        refreshNowPlayingButtons()

        // @Published fires before the value changes; deliver on the next main-loop turn
        // (and coalesce bursts) so the stores already hold the new values.
        let listChanges: [AnyPublisher<Void, Never>] = [
            library.$liked.map { _ in () }.eraseToAnyPublisher(),
            library.$recent.map { _ in () }.eraseToAnyPublisher(),
            downloads.$songs.map { _ in () }.eraseToAnyPublisher(),
            viewModel.$queue.map { _ in () }.eraseToAnyPublisher(),
            viewModel.$queueIndex.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(listChanges)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] in self?.refreshLists() }
            .store(in: &cancellables)

        viewModel.$isShuffled.map { _ in () }
            .merge(with: viewModel.$repeatMode.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refreshNowPlayingButtons() }
            .store(in: &cancellables)
        NSLog("[TuneUpCarPlay] templates ready liked=\(library.liked.count) recent=\(library.recent.count) downloads=\(downloads.songs.count) queue=\(viewModel.queue.count)")
    }

    func stop() {
        cancellables.removeAll()
        CPNowPlayingTemplate.shared.remove(self)
    }

    // MARK: - Lists

    private func refreshLists() {
        update(libraryTemplate, signature: Source.allCases.map { "\($0):\(songs(for: $0).count)" }) {
            [CPListSection(items: Source.allCases.map(makeSourceItem))]
        }
        for (source, template) in songTemplates {
            updateSongList(template, source: source)
        }
        updateQueueList(queueTemplate)
        if let upNextTemplate { updateQueueList(upNextTemplate) }
        let upcoming = viewModel.queue.count - (viewModel.queueIndex ?? 0) - 1
        CPNowPlayingTemplate.shared.isUpNextButtonEnabled = upcoming > 0
    }

    /// Replaces the template's sections unless `signature` matches what's already shown.
    private func update(_ template: CPListTemplate, signature: [String], sections: () -> [CPListSection]) {
        let key = ObjectIdentifier(template)
        guard signatures[key] != signature else { return }
        signatures[key] = signature
        template.updateSections(sections())
    }

    private func songs(for source: Source) -> [SearchItem] {
        switch source {
        case .liked: return library.liked.map(\.searchItem)
        case .recent: return library.recent.map(\.searchItem)
        case .downloads: return downloads.songs.map(\.searchItem)
        }
    }

    private func makeSourceItem(_ source: Source) -> CPListItem {
        let count = songs(for: source).count
        let item = CPListItem(
            text: source.title,
            detailText: count == 1 ? "1 song" : "\(count) songs",
            image: UIImage(systemName: source.symbol),
            accessoryImage: nil,
            accessoryType: .disclosureIndicator
        )
        item.handler = { [weak self] _, completion in
            self?.open(source)
            completion()
        }
        return item
    }

    private func open(_ source: Source) {
        let template = songTemplates[source] ?? {
            let template = CPListTemplate(title: source.title, sections: [])
            template.emptyViewTitleVariants = [source.emptyText]
            songTemplates[source] = template
            return template
        }()
        updateSongList(template, source: source)
        guard !interfaceController.templates.contains(where: { $0 === template }) else { return }
        interfaceController.pushTemplate(template, animated: true, completion: nil)
    }

    private func updateSongList(_ template: CPListTemplate, source: Source) {
        let list = Array(songs(for: source).prefix(Int(CPListTemplate.maximumItemCount)))
        let currentId = viewModel.currentItem?.id
        let signature = list.map { "\($0.id)|\($0.id == currentId)|\(downloads.isDownloaded($0.id))" }
        update(template, signature: signature) {
            [CPListSection(items: list.map { song in
                makeSongItem(song, isCurrent: song.id == currentId) { [weak self] in
                    self?.viewModel.play(song, from: list)
                    self?.showNowPlaying()
                }
            })]
        }
    }

    private func configureQueueTemplate(_ template: CPListTemplate) {
        template.emptyViewTitleVariants = ["Nothing queued"]
        template.emptyViewSubtitleVariants = ["Play a song from your Library"]
    }

    private func updateQueueList(_ template: CPListTemplate) {
        let queue = viewModel.queue
        guard let index = viewModel.queueIndex, queue.indices.contains(index) else {
            update(template, signature: []) { [] }
            return
        }
        let maxUpcoming = max(0, Int(CPListTemplate.maximumItemCount) - 1)
        let upcomingIndices = Array(queue.indices.dropFirst(index + 1).prefix(maxUpcoming))
        let signature = ["current:\(queue[index].id)"]
            + upcomingIndices.map { "\($0):\(queue[$0].id)|\(downloads.isDownloaded(queue[$0].id))" }
        update(template, signature: signature) {
            let current = makeSongItem(queue[index], isCurrent: true) { [weak self] in
                self?.showNowPlaying()
            }
            var sections = [CPListSection(items: [current], header: "Now Playing", sectionIndexTitle: nil)]
            if !upcomingIndices.isEmpty {
                let items = upcomingIndices.map { queueIndex in
                    makeSongItem(queue[queueIndex], isCurrent: false) { [weak self] in
                        guard let self else { return }
                        // Re-check: the queue may have changed since this list was built.
                        if self.viewModel.queue.indices.contains(queueIndex),
                           self.viewModel.queue[queueIndex].id == queue[queueIndex].id {
                            self.viewModel.jump(to: queueIndex)
                        } else {
                            self.viewModel.play(queue[queueIndex], from: Array(queue[queueIndex...]))
                        }
                        self.showNowPlaying()
                    }
                }
                sections.append(CPListSection(items: items, header: "Up Next", sectionIndexTitle: nil))
            }
            return sections
        }
    }

    private func makeSongItem(_ song: SearchItem, isCurrent: Bool, onSelect: @escaping () -> Void) -> CPListItem {
        let isDownloaded = downloads.isDownloaded(song.id)
        let item = CPListItem(
            text: song.title,
            detailText: song.subtitle.isEmpty ? nil : song.subtitle,
            image: artwork.cachedImage(for: song) ?? CarPlayArtworkLoader.placeholder,
            accessoryImage: isDownloaded ? UIImage(systemName: "arrow.down.circle.fill") : nil,
            accessoryType: .none
        )
        item.isPlaying = isCurrent
        item.playingIndicatorLocation = .trailing
        item.handler = { _, completion in
            onSelect()
            completion()
        }
        if artwork.cachedImage(for: song) == nil {
            artwork.load(for: song) { [weak item] image in
                item?.setImage(image)
            }
        }
        return item
    }

    // MARK: - Now Playing

    private func showNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        if interfaceController.topTemplate === nowPlaying { return }
        if interfaceController.templates.contains(where: { $0 === nowPlaying }) {
            interfaceController.pop(to: nowPlaying, animated: true, completion: nil)
        } else {
            interfaceController.pushTemplate(nowPlaying, animated: true, completion: nil)
        }
    }

    private func refreshNowPlayingButtons() {
        shuffleButton.isSelected = viewModel.isShuffled
        repeatButton.isSelected = viewModel.repeatMode != .off
        // The car draws the shuffle / repeat state from the remote command center.
        let commands = MPRemoteCommandCenter.shared()
        commands.changeShuffleModeCommand.currentShuffleType = viewModel.isShuffled ? .items : .off
        switch viewModel.repeatMode {
        case .off: commands.changeRepeatModeCommand.currentRepeatType = .off
        case .all: commands.changeRepeatModeCommand.currentRepeatType = .all
        case .one: commands.changeRepeatModeCommand.currentRepeatType = .one
        }
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([shuffleButton, repeatButton])
    }

    nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        MainActor.assumeIsolated {
            let template = upNextTemplate ?? {
                let template = CPListTemplate(title: "Up Next", sections: [])
                configureQueueTemplate(template)
                upNextTemplate = template
                return template
            }()
            updateQueueList(template)
            guard !interfaceController.templates.contains(where: { $0 === template }) else { return }
            interfaceController.pushTemplate(template, animated: true, completion: nil)
        }
    }

    nonisolated func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {}
}

/// Loads list artwork (local file for downloads, otherwise the thumbnail URL), scaled down to
/// `CPListItem.maximumImageSize` and cached in memory.
@MainActor
private final class CarPlayArtworkLoader {
    static let placeholder = UIImage(systemName: "music.note")

    private let scale: CGFloat
    private let cache = NSCache<NSString, UIImage>()
    private var pending: [String: [(UIImage) -> Void]] = [:]

    init(scale: CGFloat) {
        self.scale = scale > 0 ? scale : 2
        cache.countLimit = 300
    }

    func cachedImage(for song: SearchItem) -> UIImage? {
        cache.object(forKey: song.id as NSString)
    }

    func load(for song: SearchItem, completion: @escaping (UIImage) -> Void) {
        let key = song.id
        if pending[key] != nil {
            pending[key]?.append(completion)
            return
        }
        let source: URL? = DownloadManager.shared.localArtworkURL(for: key)
            ?? song.thumbnailUrl.flatMap(URL.init(string:))
        guard let source else { return }
        pending[key] = [completion]
        let size = CPListItem.maximumImageSize
        let scale = scale
        Task { [weak self] in
            let image = await Self.fetchImage(from: source, size: size, scale: scale)
            guard let self else { return }
            let callbacks = self.pending.removeValue(forKey: key) ?? []
            guard let image else { return }
            self.cache.setObject(image, forKey: key as NSString)
            callbacks.forEach { $0(image) }
        }
    }

    nonisolated private static func fetchImage(from url: URL, size: CGSize, scale: CGFloat) async -> UIImage? {
        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else {
            data = try? await URLSession.shared.data(from: url).0
        }
        guard let data, let image = UIImage(data: data) else { return nil }
        // Aspect-fill into a square: YouTube thumbnails are often 16:9.
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let ratio = max(size.width / image.size.width, size.height / image.size.height)
            let drawSize = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let origin = CGPoint(x: (size.width - drawSize.width) / 2, y: (size.height - drawSize.height) / 2)
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}
