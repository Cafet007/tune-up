# Android Module Mapping

Phase 0 mapping from the Android reference source to the new iOS/KMP port.

| Android source area | Port destination | Notes |
| --- | --- | --- |
| `innertube` models and parsers | `shared/src/commonMain/youtube` | First high-value shared target for search and playback resolver work. |
| `lrclib`, `kugou`, `betterlyrics`, `paxsenix` provider logic | `shared/src/commonMain/lyrics` and `shared/src/commonMain/providers` | Portable provider networking and parsing can move after playback MVP. |
| App domain models | `shared/src/commonMain/models` | Recreate only the models needed by each phase. |
| Compose UI | `iosApp` SwiftUI rewrite | Do not directly port Android screens. |
| Media3/ExoPlayer playback service | `iosApp` AVPlayer controllers | Native iOS playback owns foreground/background behavior. |
| Room database | SQLDelight or later chosen persistence layer | Decision remains open until Phase 5. |
| DataStore settings | `shared` contracts, `iosApp` UserDefaults adapter | Keep common code platform-neutral. |
| Hilt graph | Small explicit constructors/factories | Avoid introducing DI framework before the app shape is stable. |
| Android services/widgets/Auto/Quick Settings | Post-MVP iOS-specific equivalents or omitted | Not needed for search/playback MVP. |
