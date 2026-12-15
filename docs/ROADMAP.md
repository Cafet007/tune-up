# Roadmap

## Done

- Search
- Streaming playback (VISIONOS HLS → AVPlayer) with background audio and lock-screen controls
- Queue: next/previous, auto-advance, Play Next, Add to Queue, Add Songs from the queue
- Library: liked, recently played, downloads
- Offline downloads, visible in the Files app
- Home Screen, Lock Screen and Control Center widgets
- Session restore
- Settings: streaming quality, storage and history management

## Next

1. **Cleanup.** Remove code paths that are no longer used: the chunked stream
   loader, the PoToken web view, the legacy WEB resolve path, `CipherService`, and
   the silent audio loop in `TuneUpApp.swift` (only needed for the iframe fallback,
   and it costs battery). Split `ContentView.swift` into smaller files.
2. **Background downloads.** Keep downloads running when the app leaves the
   foreground (background `URLSession`).
3. **Playlists.** Create, rename, reorder, add from the song menu.
4. **Artist and album pages** from search results.
5. **Search improvements.** Suggestions, recent searches, filters (songs / videos).

## Later

- Lyrics
- Sign-in for age-restricted and private content
- Siri shortcuts
- Listening stats
- Equalizer

## Risks

| Risk | Mitigation |
| --- | --- |
| YouTube changes or blocks the VISIONOS client | Fallback chain (IOS HLS → iframe). Follow yt-dlp's default clients (see [PLAYBACK.md](PLAYBACK.md)) |
| Visitor-data requirement tightens (PoToken for HLS) | An in-app PoToken minting experiment exists in git history |
| iOS background rules | All playback goes through AVPlayer with the `.playback` audio session |
