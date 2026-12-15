# Architecture

TuneUp has two layers: a Kotlin Multiplatform module for YouTube networking and
parsing, and a SwiftUI app for everything the user sees and hears.

## Shared Kotlin module (`tuneup/shared`)

Built as the `Shared` iOS framework. Package `com.tuneup.shared.youtube`.

| File | Role |
| --- | --- |
| `YouTubeMusicSearchClient.kt` | Search requests (InnerTube `search`) |
| `SearchParser.kt`, `SearchModels.kt` | Parse search responses into `SearchItem` |
| `PlaybackResolver.kt` | Player requests per client, visitor-data fetch, HLS / download / legacy resolve paths |
| `PlaybackParser.kt`, `PlaybackModels.kt` | Pick an HLS manifest or the best direct audio format |
| `YouTubeMusicConfig.kt` | Endpoints, client versions, InnerTube context model |
| `PlaylistLinkParser.kt`, `PlaylistModels.kt` | Pull a list id out of any YouTube playlist link; Mix detection and seed video |
| `PlaylistParser.kt`, `YouTubePlaylistClient.kt` | Fetch playlists (`PlaylistService`): Mixes (`RD…`) via `next`, others via `browse VL<id>` + continuations |

Swift calls it through callback-style services (`SearchService`,
`PlaybackResolverService`, `PlaylistService`) so no Kotlin coroutine interop is needed.

## iOS app (`tuneup/iosApp/TuneUp`)

| File | Role |
| --- | --- |
| `TuneUpApp.swift` | App entry; activates the playback audio session; owns `SearchViewModel.shared` |
| `CarPlaySceneDelegate.swift` | CarPlay scene: Library / Up Next tabs, Now Playing shuffle and repeat, list artwork |
| `ContentView.swift` | Tab layout, search screen, and `SearchViewModel`: playback, queue, session restore, Now Playing info, remote commands |
| `NowPlayingView.swift` | Mini player bar, Now Playing screen, shared long-press song menu |
| `AddSongsSheet.swift` | Add Songs from the queue: browse or search the library and YouTube |
| `LibraryViews.swift` | Library tab (Liked / Recent / Downloads), the Play / Shuffle / More row shared with playlists, and Settings tab |
| `LibraryStore.swift` | Liked songs, history, saved session (JSON), `AppSettings` |
| `PlaylistStore.swift` | Local playlists (JSON), YouTube import / refresh via `PlaylistService` |
| `PlaylistViews.swift` | Library → Playlists, playlist detail, Import from YouTube sheet, Add to Playlist menu |
| `DownloadManager.swift` | Offline downloads: resolve, chunked fetch, storage, download button and list |
| `SongFiles.swift` | Downloaded audio in the Files app: file names, tags, following renames and moves |
| `NowPlayingShared.swift` | Compiled into the app and the widget: what's playing, App Group lookup, button intents |
| `WidgetBridge.swift` | Sends player changes to the widget and controls, and runs their buttons |
| `../TuneUpWidgets/` | Now Playing widget; Previous, Play / Pause and Next buttons for Control Center (iOS 18+) |
| `YouTubeIframePlayer.swift` | Hidden WKWebView player, last-resort fallback (foreground only) |
| `CipherService.swift` | Experimental signature / n-transform code, not on the active path |

### Playback flow

1. A tap calls `SearchViewModel.play(_:from:)`, which sets the queue and calls `loadAndPlay`.
2. If the song is downloaded, its local `.m4a` plays through AVPlayer.
3. Otherwise `PlaybackResolverService.resolveHls` returns an HLS manifest. The app
   picks the audio-only rendition (by the quality setting) and plays it through AVPlayer.
4. If no client returns HLS, the hidden iframe player is used.
5. When a song ends, `playNext()` advances the queue.

Details and failure modes are in [PLAYBACK.md](PLAYBACK.md).

### Storage

Downloaded audio is in `Documents/` as `Artist - Title.m4a`, with title, artist and artwork
tags. The Files app shows it as On My iPhone → TuneUp. An extended attribute holds the video
id, so the app can follow a song that is renamed or moved to a subfolder. Deleting the file
removes the download.

Everything else is under `Application Support/`:

- `Library/liked.json`, `Library/recent.json`, `Library/session.json`, `Library/playlists.json`
- `Downloads/index.json`, `Downloads/<videoId>.jpg`, and downloads in progress. Older versions
  kept the audio here; it moves to `Documents/` at launch. (Downloads are excluded from iCloud backup.)
- App Group container: `now-playing.json` and artwork for the widget. SideStore renames the group
  when it re-signs the app, so `TuneUpShared.appGroup` reads the name from the provisioning profile.
- Settings in `UserDefaults` (`streamQuality`)

## Technology choices

| Need | Choice |
| --- | --- |
| UI | SwiftUI |
| Audio playback | AVPlayer + AVAudioSession (`.playback`, long-form audio) |
| Lock screen / Control Center | MPNowPlayingInfoCenter + MPRemoteCommandCenter |
| CarPlay | CarPlay framework templates (`CPTabBarTemplate`, `CPListTemplate`, `CPNowPlayingTemplate`) |
| Networking (shared) | Ktor with the Darwin engine |
| JSON | kotlinx.serialization |
| Persistence | JSON files + UserDefaults (simple enough for now) |
| Images | SwiftUI `AsyncImage`; downloaded artwork stored as files |
