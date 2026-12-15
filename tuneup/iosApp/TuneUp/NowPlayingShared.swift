import AppIntents
import Foundation

/// Shared by the app and the widget extension (compiled into both targets). The app writes
/// what's playing into the App Group container; the widget reads it.
enum TuneUpShared {
    private static let baseAppGroup = "group.com.sergelen.TuneUp"
    /// The group this copy was signed with. SideStore and AltStore add the team id to the name
    /// when they re-sign the app, so the real name is read from the provisioning profile.
    /// The simulator has no profile and uses the plain name.
    static let appGroup = signedAppGroup(base: baseAppGroup) ?? baseAppGroup

    static let nowPlayingWidgetKind = "NowPlayingWidget"
    static let playPauseControlKind = "PlayPauseControl"
    static let nextSongControlKind = "NextSongControl"
    static let previousSongControlKind = "PreviousSongControl"
    /// Opens Now Playing in the app.
    static let nowPlayingURL = URL(string: "tuneup://now-playing")!

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    private static func signedAppGroup(base: String) -> String? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return appGroup(inProfile: data, base: base)
    }

    /// A provisioning profile is a signed container around an XML property list.
    static func appGroup(inProfile data: Data, base: String) -> String? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return nil }
        return groups.first { $0 == base } ?? groups.first { $0.hasPrefix(base + ".") }
    }
}

/// What the widget shows. Progress is derived from `elapsed` at `capturedAt`, so the widget
/// can animate it without the app writing every second.
struct NowPlayingSnapshot: Codable, Equatable {
    var songID: String
    var title: String
    var artist: String
    var isPlaying: Bool
    var elapsed: Double
    var duration: Double
    var capturedAt: Date
    var hasNext: Bool
    var hasPrevious: Bool
    var isDownloaded: Bool

    /// When the song started, given the captured position (for timer-driven progress).
    var startDate: Date { capturedAt.addingTimeInterval(-elapsed) }
    var endDate: Date { startDate.addingTimeInterval(duration) }

    func progress(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        let position = isPlaying ? date.timeIntervalSince(startDate) : elapsed
        return min(1, max(0, position / duration))
    }

    /// False once the song should have ended, in case the app was closed while playing.
    var isStillPlaying: Bool {
        isPlaying && (duration <= 0 || endDate > Date())
    }

    private static var fileURL: URL? {
        TuneUpShared.containerURL?.appendingPathComponent("now-playing.json")
    }

    static var artworkURL: URL? {
        TuneUpShared.containerURL?.appendingPathComponent("now-playing-artwork.jpg")
    }

    static func load() -> NowPlayingSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(NowPlayingSnapshot.self, from: data)
    }

    /// Nil clears it (nothing playing).
    static func save(_ snapshot: NowPlayingSnapshot?) {
        guard let url = fileURL else { return }
        if let snapshot, let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - Widget buttons

enum PlaybackCommand: String {
    case togglePlayPause, next, previous
}

/// The app installs `handler` at launch. `AudioPlaybackIntent`s run in the app's process
/// (iOS launches it in the background if needed), so the widget never calls this itself.
@MainActor
enum PlaybackCommandCenter {
    static var handler: ((PlaybackCommand) -> Void)?
}

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play or Pause"
    static var description = IntentDescription("Plays or pauses the current song in TuneUp.")

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { PlaybackCommandCenter.handler?(.togglePlayPause) }
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Next Song"
    static var description = IntentDescription("Skips to the next song in TuneUp.")

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { PlaybackCommandCenter.handler?(.next) }
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Previous Song"
    static var description = IntentDescription("Goes back to the previous song in TuneUp.")

    init() {}

    func perform() async throws -> some IntentResult {
        await MainActor.run { PlaybackCommandCenter.handler?(.previous) }
        return .result()
    }
}
