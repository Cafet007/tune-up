# Phase B — Cipher + N-Transform (next porting step)

## State at end of Phase A

- **Phase 4 (background audio + lock screen)**: done. `UIBackgroundModes: [audio]` set via `Metrolist/Info.plist`; `AVAudioSession.setCategory(.playback, mode: .default, policy: .longFormAudio)`; `MPNowPlayingInfoCenter` populated with title/artist/duration/artwork; `MPRemoteCommandCenter` wired for play/pause/toggle/stop/seek/skip±15s. **Note**: Now Playing widget only renders when audio is actually playing — currently masked by the playback-stalls bug below.
- **Phase A (PoToken + sig timestamp in player body)**: done. Swift mints both `playerRequestPoToken` and `streamingDataPoToken` via `YouTubePoTokenService.webPoTokens(videoId:)`. Kotlin `PlayerBody` now carries `playbackContext.signatureTimestamp` (hardcoded `20543` — works for current player.js, breaks on every YouTube update), `serviceIntegrityDimensions.poToken`, and `Client.visitorData`. WEB_REMIX is preferred when tokens are present.
- **WEB_REMIX now reaches the server happily** — verified by the log line `resolver ✗ client=YouTube Music Web: Audio stream needs cipher/n-transform handling before playback. This is the next porting step.` That's the parser rejecting `signatureCipher`-only formats; it's the expected blocker for Phase B.

## Confirmed dead ends (do not retry)

- **Different InnerTube clients** — IOS, IPADOS, ANDROID_NO_SDK, ANDROID_VR_1_43, ANDROID_VR_1_61. Either rate-limited (~1 MB per IP per URL) or return "Sign in to confirm you're not a bot" / "No playable audio stream".
- **URL refresh on 403** — refreshed URLs immediately 403 on the same range. Rate limit is **per-IP**, not per-URL.
- **`Connection: close` per chunk** — same 403 pattern. Not a TCP keepalive issue.
- **Single GET with no Range header** — googlevideo replies HTTP 403 instantly. The server **requires** a Range header. "Download first, then play" is **not** a workaround.
- **Bounded vs open-ended Range** — `bytes=N-` and `bytes=N-M` both 403 after the first ~1 MB.

## What Phase B needs

The only path forward: implement the cipher pipeline so WEB_REMIX URLs become playable. WEB_REMIX is the only client whose URLs serve unlimited sequential ranges (the PoToken in body + signed URL + n-transform combination lifts the per-IP throttle).

### 1. Fetch + cache player base.js (Swift, ~150 LOC)

Mirror [`PlayerJsFetcher.kt`](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/PlayerJsFetcher.kt):

1. GET `https://www.youtube.com/iframe_api` with a desktop User-Agent.
2. Regex out player hash: `/s/player/([a-f0-9]{8})/`.
3. GET `https://www.youtube.com/s/player/{hash}/player_ias.vflset/en_US/base.js`.
4. Cache to `FileManager.default.urls(for: .cachesDirectory)` with a 6 h TTL, keyed by hash.

### 2. Extract sig + n functions from base.js (Swift, ~250 LOC)

Mirror [`FunctionNameExtractor.kt`](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/FunctionNameExtractor.kt) — these are pure-regex transforms, ports straight over:

- **Signature timestamp** — single integer in base.js, e.g. `signatureTimestamp:20543`. Replaces the current hardcoded value.
- **Signature function** — usually two letters (e.g. `JI`, `hJ`). Multiple regex variants for legacy vs 2025+ player versions.
- **N-transform function** — currently most common pattern: `.get("n"))&&(b=FUNC[IDX](VAR)`.
- **Hardcoded fallback configs** for known player hashes (`74edf1a3`, `f4c47414`) — included in the Android source for when regex fails.

⚠ **These regex patterns rot.** YouTube ships new player.js roughly every 2-4 weeks; expect to update patterns from upstream Metrolist periodically.

### 3. JavaScriptCore runner (Swift, ~100 LOC)

Replace Android's `CipherWebView` (uses WebView for JS execution) with iOS's native `JSContext` (much simpler, no UI):

```swift
import JavaScriptCore

final class CipherJSRunner {
    private let context = JSContext()!

    init(playerJs: String, sigFuncName: String, nFuncName: String) {
        context.evaluateScript(playerJs)
        // expose sig and n via wrapper functions
        context.evaluateScript("""
            function __decipherSignature(s) { return \(sigFuncName)(s); }
            function __transformN(n) { return \(nFuncName)(n); }
        """)
    }

    func decipher(_ s: String) -> String? {
        context.objectForKeyedSubscript("__decipherSignature")
            .call(withArguments: [s])?.toString()
    }

    func transformN(_ n: String) -> String? {
        context.objectForKeyedSubscript("__transformN")
            .call(withArguments: [n])?.toString()
    }
}
```

JSContext is iOS 7+; no WKWebView round-trip overhead; thread-safe within a single context.

### 4. Kotlin parser tweak (~20 LOC)

In `PlaybackParser.kt`, when `requiresStreamPoToken == true`, **don't drop** `signatureCipher`-only formats — surface them alongside (or in lieu of) `format.url`. Add `signatureCipher` and a flag like `needsNTransform` to `PlaybackResolveResult`. Swift then decides whether to run JS post-processing.

### 5. Swift wire-up (~50 LOC)

After resolve returns a WEB_REMIX result:

1. If `signatureCipher` is set → parse `s`, `sp`, `url` from it; call `runner.decipher(s)`; build URL with `&{sp}=<deciphered>`.
2. Find `&n=` in URL; call `runner.transformN(n)`; replace in URL.
3. Append `&pot={streamingDataPoToken}`.
4. Hand to `StreamResourceLoader` as today (chunked Range fetch will now work — no more 1 MB throttle).

## Architecture suggestion

Keep all JS execution + base.js extraction in Swift (clean isolation, no KMP serialization headaches). Kotlin's only job is:

- Send PoToken + sig timestamp in player body (done in Phase A).
- Parse the response with `signatureCipher` carried through (Phase B step 4).
- Return the raw obfuscated URL components to Swift.

Swift handles the JS-heavy bits via JavaScriptCore.

## Time estimate

~6-8 focused hours. The biggest risk is regex extraction breaking against the current player.js — budget time to compare against [the Android CipherDeobfuscator git history](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/) for the latest working patterns.

## Verifying

Once Phase B is in:

1. Tap a track → log should show `resolver ✓ client=YouTube Music Web` and a chunked download of the **full** file with no 403s.
2. Audio plays continuously through to the end (~3-4 minutes, not 59 s).
3. Lock screen / Control Center / hardware media keys all light up because audio is genuinely playing.

## Related files

- Swift entry point: [`iosApp/Metrolist/ContentView.swift`](../iosApp/Metrolist/ContentView.swift) — search for `webPoTokens`, `StreamResourceLoader`, `webRemixSignatureTimestamp`.
- Kotlin resolver: [`shared/src/commonMain/kotlin/com/metrolist/shared/youtube/PlaybackResolver.kt`](../shared/src/commonMain/kotlin/com/metrolist/shared/youtube/PlaybackResolver.kt) — see `WebClientContext` and `PlayerBody`.
- Android references to port:
  - [`metrolist_source/.../cipher/PlayerJsFetcher.kt`](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/PlayerJsFetcher.kt) (~280 LOC)
  - [`metrolist_source/.../cipher/FunctionNameExtractor.kt`](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/FunctionNameExtractor.kt) (~390 LOC)
  - [`metrolist_source/.../cipher/CipherDeobfuscator.kt`](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/CipherDeobfuscator.kt) (~270 LOC, orchestration only — replace with simpler Swift)
  - [`metrolist_source/.../cipher/CipherWebView.kt`](../../metrolist_source/app/src/main/kotlin/com/metrolist/music/utils/cipher/CipherWebView.kt) (~585 LOC — **skip**, JSContext replaces it)
