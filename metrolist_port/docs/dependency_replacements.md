# Dependency Replacement Table

| Android dependency or API | iOS/KMP replacement | Phase |
| --- | --- | --- |
| Jetpack Compose | SwiftUI | 0-1 |
| Android Activity and lifecycle wiring | SwiftUI `App` and scene lifecycle | 0-1 |
| Ktor OkHttp/CIO engine | Ktor Darwin engine on iOS | 1 |
| kotlinx.serialization | kotlinx.serialization | 1 |
| Media3/ExoPlayer | AVPlayer and AVAudioSession | 3 |
| MediaSession and notification controls | MPRemoteCommandCenter and MPNowPlayingInfoCenter | 4 |
| Android foreground service | iOS background audio capability | 4 |
| Room | SQLDelight preferred, revisit before Phase 5 | 5 |
| DataStore | UserDefaults behind settings contract | 5 |
| Android Keystore/session storage | Keychain adapter | 7 |
| Android DownloadManager/SimpleCache | URLSessionDownloadTask and app-private files | 6 |
| Coil Compose image loading | SwiftUI `AsyncImage` or small native image loader | 1 |
| Hilt | Explicit dependency assembly | 0-1 |
