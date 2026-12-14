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

## Manual checklist

- [ ] Search and play a song; the Now Playing format shows `application/x-mpegURL`
- [ ] Lock the phone; playback continues; lock-screen title, artwork and controls work
- [ ] Next / previous from the app and the lock screen; auto-advance at song end
- [ ] Like a song; it appears in Library → Liked
- [ ] Download a song; with Airplane Mode on, it plays from Library → Downloads
- [ ] Kill and relaunch the app; the last song and position are restored
- [ ] Mobile data (Wi-Fi off) streaming works
