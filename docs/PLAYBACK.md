# Playback

How TuneUp turns a YouTube video ID into audio, and what to check when it stops
working.

## Current approach

Streaming:

1. Fetch anonymous visitor data from the `youtube.com` homepage (`VISITOR_DATA`
   in the page config). Cached for the session.
2. Send a `player` request as the **VISIONOS** InnerTube client, with the visitor
   data in the context and the `X-Goog-Visitor-Id` header.
3. Take `streamingData.hlsManifestUrl`, fetch the master playlist, and choose an
   `#EXT-X-MEDIA:TYPE=AUDIO` rendition: GROUP-ID 234 is about 128 kbps AAC, 233 is
   about 48 kbps HE-AAC.
4. Play that playlist with AVPlayer. HLS segments aren't throttled and need no
   signature or n-parameter handling.

If VISIONOS fails, the **IOS** client is tried for HLS. That only works for some
videos. The last resort is the hidden iframe player, which can't play in the
background.

Downloads use the same VISIONOS request but take the best direct `audio/mp4`
format (usually itag 140). They fetch it with sequential 1 MB `Range` requests.
These URLs aren't throttled either.

Measured on 2026-12-14: 12 of 12 popular songs returned HLS via VISIONOS, and
full-length downloads completed.

## Approaches that don't work (as of 2026-12)

| Approach | Result |
| --- | --- |
| Direct (progressive) URLs from IOS / Android clients without a PoToken | HTTP 403 after about 1 MB |
| WEB, MWEB, TVHTML5 clients | SABR-only streaming data: no URLs, no HLS |
| WEB client HLS (Safari) | Segments return 403 |
| VISIONOS without visitor data | "Sign in to confirm you're not a bot" |
| Refreshing URLs on 403, `Connection: close`, open vs bounded ranges | Same 403. The limit is per IP, not per URL |
| Fetching a stream URL on a server and playing it on the phone | URLs are tied to the IP that requested them |

## When playback breaks

YouTube changes clients every few months. In order:

1. Check the logs (`[TuneUpHLS]`, `[TuneUpDownload]`) for the failing client and reason.
2. Compare with yt-dlp, which tracks these changes closely:
   - default clients: `_DEFAULT_CLIENTS` in `yt_dlp/extractor/youtube/_video.py`
   - client configs: `INNERTUBE_CLIENTS` in `yt_dlp/extractor/youtube/_base.py`
3. Update `visionOsClient` (or add the new default client) in `PlaybackResolver.kt`.
   Keep the IOS / iframe fallbacks.
4. Test with curl first, then in the simulator (see [TESTING.md](TESTING.md)).

If a future client needs signature or n-parameter solving, yt-dlp's solver
(`yt.solver.lib.js` + `yt.solver.core.js` from the `yt-dlp/ejs` releases) runs
in JavaScriptCore. It was tested against player `b6fad11a` and solved both
challenge types in about 2.5 s.

## Known limitations

- Downloads stop if the app leaves the foreground mid-download.
- Age-restricted, private and members-only videos aren't supported (no sign-in).
- The iframe fallback plays in the foreground only.
