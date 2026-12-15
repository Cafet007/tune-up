import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Timeline

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: NowPlayingSnapshot?
    let artwork: UIImage?
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), snapshot: .preview, artwork: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        let entry = currentEntry()
        completion(context.isPreview && entry.snapshot == nil
            ? NowPlayingEntry(date: Date(), snapshot: .preview, artwork: nil)
            : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let entry = currentEntry()
        // The app reloads the widget on every change. While playing, also refresh when the
        // song should end, so a stale widget never shows a finished song as playing.
        if let snapshot = entry.snapshot, snapshot.isPlaying, snapshot.duration > 0, snapshot.endDate > Date() {
            completion(Timeline(entries: [entry], policy: .after(snapshot.endDate.addingTimeInterval(2))))
        } else {
            completion(Timeline(entries: [entry], policy: .never))
        }
    }

    private func currentEntry() -> NowPlayingEntry {
        let snapshot = NowPlayingSnapshot.load()
        let artwork = snapshot == nil ? nil : NowPlayingSnapshot.artworkURL
            .flatMap { UIImage(contentsOfFile: $0.path) }
        return NowPlayingEntry(date: Date(), snapshot: snapshot, artwork: artwork)
    }
}

extension NowPlayingSnapshot {
    static let preview = NowPlayingSnapshot(
        songID: "preview",
        title: "Song Title",
        artist: "Artist",
        isPlaying: true,
        elapsed: 64,
        duration: 210,
        capturedAt: Date(),
        hasNext: true,
        hasPrevious: true,
        isDownloaded: false
    )
}

// MARK: - Widget

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TuneUpShared.nowPlayingWidgetKind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("See what's playing in TuneUp and control it.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemMedium: MediumView(snapshot: snapshot, artwork: entry.artwork)
                case .accessoryRectangular: RectangularView(snapshot: snapshot)
                case .accessoryInline: InlineView(snapshot: snapshot)
                default: SmallView(snapshot: snapshot, artwork: entry.artwork)
                }
            } else {
                EmptyStateView(family: family)
            }
        }
        .widgetURL(TuneUpShared.nowPlayingURL)
        .containerBackground(for: .widget) {
            WidgetBackground(artwork: entry.artwork, isAccessory: family.isAccessory)
        }
    }
}

private extension WidgetFamily {
    var isAccessory: Bool {
        self == .accessoryRectangular || self == .accessoryInline || self == .accessoryCircular
    }
}

// MARK: - Pieces

/// Blurred artwork under a dark wash, like the app's Now Playing screen.
private struct WidgetBackground: View {
    let artwork: UIImage?
    let isAccessory: Bool

    var body: some View {
        if isAccessory {
            Color.clear
        } else {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.15, green: 0.08, blue: 0.36), Color(red: 0.84, green: 0.16, blue: 0.47)],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
                if let artwork {
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 30)
                        .opacity(0.8)
                }
                Color.black.opacity(0.35)
            }
        }
    }
}

private struct Artwork: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.15)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
    }
}

/// Animates by itself while playing (no app updates needed); static when paused.
private struct ProgressLine: View {
    let snapshot: NowPlayingSnapshot

    var body: some View {
        Group {
            if snapshot.isPlaying, snapshot.duration > 0, snapshot.endDate > Date() {
                ProgressView(timerInterval: snapshot.startDate...snapshot.endDate, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                ProgressView(value: snapshot.progress(at: Date()))
            }
        }
        .progressViewStyle(.linear)
        .tint(.white)
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let size: CGFloat

    var body: some View {
        Button(intent: TogglePlaybackIntent()) {
            ZStack {
                Circle().fill(.white)
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.black)
                    .offset(x: isPlaying ? 0 : size * 0.04)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

private struct TransportButton<Intent: AppIntent>: View {
    let intent: Intent
    let symbol: String
    let label: String
    var size: CGFloat = 40

    var body: some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: size / 2, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private func timeText(_ seconds: Double) -> String {
    let total = Int(max(0, seconds).rounded())
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

// MARK: - Families

/// Also the car's mini player: CarPlay shows small widgets, with no CarPlay entitlement needed.
private struct SmallView: View {
    let snapshot: NowPlayingSnapshot
    let artwork: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(image: artwork, size: 42)
            Spacer(minLength: 4)
            Text(snapshot.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(.white)
            if !snapshot.artist.isEmpty {
                Text(snapshot.artist)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.75))
            }
            ProgressLine(snapshot: snapshot)
                .padding(.vertical, 4)
            HStack(spacing: 0) {
                TransportButton(intent: PreviousTrackIntent(), symbol: "backward.fill", label: "Previous", size: 34)
                Spacer(minLength: 0)
                PlayPauseButton(isPlaying: snapshot.isPlaying, size: 34)
                Spacer(minLength: 0)
                TransportButton(intent: NextTrackIntent(), symbol: "forward.fill", label: "Next", size: 34)
                    .opacity(snapshot.hasNext ? 1 : 0.4)
                    .disabled(!snapshot.hasNext)
            }
        }
    }
}

private struct MediumView: View {
    let snapshot: NowPlayingSnapshot
    let artwork: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            Artwork(image: artwork, size: 118)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: snapshot.isPlaying ? "waveform" : "pause.circle")
                    Text(snapshot.isPlaying ? "NOW PLAYING" : "PAUSED")
                    if snapshot.isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                Text(snapshot.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                    .foregroundStyle(.white)
                Text(snapshot.artist)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 2)
                ProgressLine(snapshot: snapshot)
                HStack {
                    if snapshot.isPlaying {
                        Text(snapshot.startDate, style: .timer)
                    } else {
                        Text(timeText(snapshot.elapsed))
                    }
                    Spacer()
                    Text(timeText(snapshot.duration))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
                HStack {
                    TransportButton(intent: PreviousTrackIntent(), symbol: "backward.fill", label: "Previous")
                    Spacer()
                    PlayPauseButton(isPlaying: snapshot.isPlaying, size: 36)
                    Spacer()
                    TransportButton(intent: NextTrackIntent(), symbol: "forward.fill", label: "Next")
                        .opacity(snapshot.hasNext ? 1 : 0.4)
                        .disabled(!snapshot.hasNext)
                }
            }
        }
    }
}

private struct RectangularView: View {
    let snapshot: NowPlayingSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: snapshot.isPlaying ? "play.fill" : "pause.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(snapshot.title)
                    .font(.headline)
                    .lineLimit(1)
            }
            Text(snapshot.artist)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(.secondary)
            ProgressLine(snapshot: snapshot)
                .tint(.primary)
        }
        .widgetAccentable()
    }
}

private struct InlineView: View {
    let snapshot: NowPlayingSnapshot

    var body: some View {
        Label("\(snapshot.title)", systemImage: snapshot.isPlaying ? "play.fill" : "pause.fill")
    }
}

private struct EmptyStateView: View {
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("TuneUp", systemImage: "music.note")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text("TuneUp").font(.headline)
                Text("Nothing playing").font(.caption).foregroundStyle(.secondary)
            }
        default:
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: 28, weight: .semibold))
                Text("Nothing Playing")
                    .font(.system(size: 14, weight: .semibold))
                Text("Tap to open TuneUp")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
