# TuneUp

TuneUp is an iPhone music player that streams songs from YouTube. It's a native
SwiftUI app with a Kotlin Multiplatform module for networking and parsing.

## Features

- Search songs and artists
- Background playback with lock-screen and Control Center controls
- Queue with next/previous, auto-advance, Play Next and Add to Queue
- Library: liked songs, recently played, offline downloads
- Offline downloads (AAC 128 kbps `.m4a`, saved with artwork)
- Restores the last song, position and queue after relaunch
- Streaming quality setting (128 kbps or 48 kbps)

## Repository layout

```
tuneup/
  shared/      Kotlin Multiplatform module: YouTube search + playback resolving
  iosApp/      SwiftUI app (TuneUp.xcodeproj)
  backend/     Optional yt-dlp resolver service (not used by the app)
docs/          Architecture, playback, testing and roadmap notes
```

## Requirements

- macOS with Xcode 27 or later (iOS 17.6+ deployment target)
- JDK 21 (`brew install openjdk@21`) for the Kotlin build

## Build and run

Open `tuneup/iosApp/TuneUp.xcodeproj` in Xcode, pick a simulator or your iPhone,
and press Run. The **Build Shared KMP Framework** build phase compiles the Kotlin
module before the Swift code, so no separate step is needed.

From the command line:

```bash
cd tuneup
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
  ./gradlew :shared:iosSimulatorArm64Test

xcodebuild -project iosApp/TuneUp.xcodeproj -scheme TuneUp \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

See [docs/TESTING.md](docs/TESTING.md) for installing on an iPhone and for the
debug launch hooks.

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how the code is organized
- [docs/PLAYBACK.md](docs/PLAYBACK.md): how streams are resolved, and what to do when YouTube changes
- [docs/TESTING.md](docs/TESTING.md): unit tests, simulator hooks, device installs
- [docs/ROADMAP.md](docs/ROADMAP.md): what's done and what's next
