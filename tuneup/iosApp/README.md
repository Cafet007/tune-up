# TuneUp iOS App

SwiftUI app target. Open `TuneUp.xcodeproj` in Xcode and press Run.

The target's **Build Shared KMP Framework** build phase compiles and embeds the
Kotlin Multiplatform `Shared` framework before the Swift sources are compiled.

See the repository [README](../../README.md) and [docs/](../../docs) for
architecture, playback and testing notes.

## Sideload with SideStore

```sh
scripts/build-ipa.sh        # writes build/ipa/TuneUp.ipa
```

Send `TuneUp.ipa` to the iPhone (AirDrop or Files), then in SideStore go to
**My Apps → +** and pick the file. Keep LocalDevVPN on while installing and
refreshing. A free Apple ID signs apps for 7 days, so refresh TuneUp in
SideStore at least once a week. CarPlay needs a paid entitlement and is not
included in sideloaded builds.
