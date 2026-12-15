# Testing

## Unit tests (shared Kotlin)

```bash
cd tuneup
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
  ./gradlew :shared:iosSimulatorArm64Test
```

Covers the search, playback and playlist parsers (including HLS manifest selection,
playlist link shapes, Mix vs `browse` fetching and continuation paging).

## Simulator

Xcode 27 ships the simulator as **DeviceHub**
(`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`). Build and install:

```bash
SIM=<simulator UDID from `xcrun simctl list devices`>
xcodebuild -project tuneup/iosApp/TuneUp.xcodeproj -scheme TuneUp \
  -destination "id=$SIM" -derivedDataPath /tmp/tuneup-dd build
xcrun simctl install $SIM /tmp/tuneup-dd/Build/Products/Debug-iphonesimulator/TuneUp.app
```

### Debug launch hooks

Debug builds read these environment variables at launch, so flows can be tested
without tapping. Pass them with the `SIMCTL_CHILD_` prefix:

| Variable | Effect |
| --- | --- |
| `TUNEUP_AUTOPLAY_QUERY=<query>` | Search and play the first result (rest of the results queued) |
| `TUNEUP_AUTODOWNLOAD=1` | With the above: download the first result, then play it offline |
| `TUNEUP_TEST_ADVANCE=1` | With the above: seek near the end to check auto-advance |
| `TUNEUP_TEST_RESUME=1` | Press play on a restored session |
| `TUNEUP_OPEN_TAB=library\|settings` | Open a tab |
| `TUNEUP_OPEN_PLAYER=1` | Open Now Playing |
| `TUNEUP_IMPORT_PLAYLIST=<link>` | Import a YouTube playlist and open it in Library → Playlists |
| `TUNEUP_PLAYLIST_PLAY_INDEX=<n>` | With the above: play the playlist's n-th song (rest queued) |
| `TUNEUP_FORCE_IFRAME=1` | Skip HLS and play through the iframe fallback |

Example:

```bash
SIMCTL_CHILD_TUNEUP_AUTOPLAY_QUERY="daft punk" \
  xcrun simctl launch --console-pty $SIM com.sergelen.TuneUp
```

Debug builds log the playback position every 5 s as
`[TuneUpPlayback] t=<s> appState=<0 active, 2 background>`. To check background
playback, open another app (`xcrun simctl launch $SIM com.apple.Preferences`) and
watch the position keep advancing.

## iPhone

1. Connect and unlock the phone, and turn on Developer Mode
   (Settings → Privacy & Security).
2. Make sure Xcode is signed in to your Apple ID (Settings → Accounts).
3. Build and install:

   ```bash
   DEVICE=<UDID from `xcrun devicectl list devices`>
   xcodebuild -project tuneup/iosApp/TuneUp.xcodeproj -scheme TuneUp \
     -destination "id=$DEVICE" -derivedDataPath /tmp/tuneup-dd-device \
     -allowProvisioningUpdates build
   xcrun devicectl device install app --device $DEVICE \
     /tmp/tuneup-dd-device/Build/Products/Debug-iphoneos/TuneUp.app
   ```

4. The first time, trust the developer profile on the phone: Settings → General →
   VPN & Device Management.

With a free Apple ID the installed app expires after 7 days; reinstall to renew.

## CarPlay

TuneUp is a CarPlay audio app (`CarPlaySceneDelegate.swift`): a tab bar with
**Library** (Liked Songs, Recently Played, Downloads) and **Up Next**, and the
system Now Playing screen with shuffle and repeat buttons. Tapping a song plays
it with the rest of that list queued. The phone and the car share one
`SearchViewModel` (`SearchViewModel.shared`), so either side can drive playback.

### Simulator

The CarPlay entitlement (`TuneUp/TuneUp.entitlements`,
`com.apple.developer.carplay-audio`) is only applied to simulator builds, through
the build setting `CODE_SIGN_ENTITLEMENTS[sdk=iphonesimulator*]` in the Debug
configuration. The simulator does not check that Apple granted it.

1. Build and install for a simulator as above, then launch TuneUp once.
2. In the simulator window: **I/O → External Displays → CarPlay**. A CarPlay
   window opens; TuneUp appears on its home screen.
3. Open TuneUp in the CarPlay window. Check:
   - Library shows song counts; each row opens its list with artwork; a
     downloaded song shows a download badge.
   - Tapping a song starts it and opens Now Playing; the rest of the list is in
     Up Next (Up Next tab, or the Up Next button on Now Playing).
   - Shuffle and repeat buttons on Now Playing change the phone's queue / repeat mode.
   - On iOS 27, the mini player shows over the lists, also for a restored song before it plays.
   - Liking, downloading or playing a song on the phone updates the CarPlay lists.
4. Logs: `[TuneUpCarPlay] connected`, `templates ready …`, `disconnected`
   (`xcrun simctl spawn $SIM log stream --predicate 'eventMessage CONTAINS "TuneUpCarPlay"'`).

Screenshots of the CarPlay screen: `xcrun simctl io $SIM screenshot --display=<id> car.png`
(`xcrun simctl io $SIM enumerate` lists the display ids once the CarPlay window is open).

### In the car without the CarPlay entitlement

These work with a free Apple ID:

- The small TuneUp widget, on CarPlay's widget screen (iOS 26+): on the iPhone, Settings →
  General → CarPlay → your car → Widgets. Its buttons need a touchscreen.
- The car's own Now Playing screen, with Next and Previous.

### Real car (needs Apple approval)

Device builds are signed **without** the CarPlay entitlement, because a personal
team cannot sign an entitlement Apple hasn't granted (signing would fail). So on
a real iPhone TuneUp does not appear in CarPlay until:

1. Request the CarPlay audio entitlement at
   <https://developer.apple.com/contact/carplay/> (needs a paid Apple Developer
   Program membership; Apple reviews each request).
2. Once granted, the CarPlay Audio capability is enabled for the App ID
   (`com.sergelen.TuneUp`). Regenerate the provisioning profile (Xcode does this
   with automatic signing, or `-allowProvisioningUpdates`).
3. Apply the entitlements file to device builds too: in the TuneUp target, set
   `CODE_SIGN_ENTITLEMENTS = TuneUp/TuneUp.entitlements` (unconditional) for Debug
   and Release.
4. Build, install, connect the phone to the car (USB or wireless CarPlay).

## Manual checklist

- [ ] Search and play a song; the Now Playing format shows `application/x-mpegURL`
- [ ] Lock the phone; playback continues; lock-screen title, artwork and controls work
- [ ] Next / previous from the app and the lock screen; auto-advance at song end
- [ ] Control Center and Lock Screen player show Next / Previous, not 15 s skip (not in the simulator)
- [ ] Control Center → + → Add a Control → TuneUp: Previous, Play / Pause and Next work
- [ ] Downloaded songs show in Files → On My iPhone → TuneUp; renaming one keeps it in the app, deleting one removes it
- [ ] Liked, Recent, Downloads and playlists: Play starts from the top in order, Shuffle turns shuffle on, ⋯ queues the whole list
- [ ] Queue → +: songs tapped with Play Next play next, in the order they were tapped
- [ ] Like a song; it appears in Library → Liked
- [ ] Download a song; with Airplane Mode on, it plays from Library → Downloads
- [ ] Kill and relaunch the app; the last song and position are restored
- [ ] Mobile data (Wi-Fi off) streaming works
- [ ] CarPlay simulator: Library lists, tap to play, Now Playing shuffle / repeat, Up Next
