import SwiftUI
import WidgetKit

@main
struct TuneUpWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        if #available(iOS 18.0, *) {
            PreviousSongControl()
            PlayPauseControl()
            NextSongControl()
        }
    }
}
