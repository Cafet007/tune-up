import AppIntents
import SwiftUI
import WidgetKit

// Buttons for Control Center, the Lock Screen and the Action button (iOS 18 and later).
// Their intents run in the app's process, like the widget's buttons.

@available(iOS 18.0, *)
struct NextSongControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: TuneUpShared.nextSongControlKind) {
            ControlWidgetButton(action: NextTrackIntent()) {
                Label("Next Song", systemImage: "forward.fill")
            }
        }
        .displayName("Next Song")
        .description("Skips to the next song in TuneUp.")
    }
}

@available(iOS 18.0, *)
struct PreviousSongControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: TuneUpShared.previousSongControlKind) {
            ControlWidgetButton(action: PreviousTrackIntent()) {
                Label("Previous Song", systemImage: "backward.fill")
            }
        }
        .displayName("Previous Song")
        .description("Goes back to the previous song in TuneUp.")
    }
}

@available(iOS 18.0, *)
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: TuneUpShared.playPauseControlKind, provider: Provider()) { isPlaying in
            ControlWidgetButton(action: TogglePlaybackIntent()) {
                Label(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill")
            }
        }
        .displayName("Play or Pause")
        .description("Plays or pauses the current song in TuneUp.")
    }

    struct Provider: ControlValueProvider {
        let previewValue = false

        func currentValue() async throws -> Bool {
            NowPlayingSnapshot.load()?.isStillPlaying ?? false
        }
    }
}
