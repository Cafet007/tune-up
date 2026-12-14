package com.tuneup.shared.youtube

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** One response's worth of playlist items, plus the token for the next page (if any). */
internal data class PlaylistPage(
    val title: String?,
    val author: String?,
    val items: List<SearchItem>,
    val continuation: String?,
    val visitorData: String?,
)

/**
 * Parses InnerTube playlist responses (WEB client):
 * - `next` with a `playlistId` (Mixes): `playlistPanelVideoRenderer` items.
 * - `browse` with `VL<listId>`: `lockupViewModel` items (2026 layout) or the older
 *   `playlistVideoRenderer`, plus a continuation token every 100 items.
 * - `browse` with a continuation token: `appendContinuationItemsAction` items.
 */
internal object PlaylistParser {
    private val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    }

    // MARK: next (Mix)

    fun parseMix(jsonText: String): PlaylistPage {
        val root = parseRoot(jsonText)
        val playlist = root
            .obj("contents")
            ?.obj("twoColumnWatchNextResults")
            ?.obj("playlist")
            ?.obj("playlist")
            ?: throw PlaylistFetchException(alertText(root) ?: "This mix isn't available.")

        val items = playlist.array("contents").orEmpty()
            .mapNotNull { it.objectOrNull()?.obj("playlistPanelVideoRenderer") }
            .mapNotNull(::parsePanelVideo)
            .distinctBy { it.id }

        return PlaylistPage(
            title = playlist.string("title") ?: playlist.obj("titleText")?.text(),
            author = playlist.obj("longBylineText")?.text(),
            items = items,
            continuation = null,
            visitorData = visitorData(root),
        )
    }

    private fun parsePanelVideo(renderer: JsonObject): SearchItem? {
        // Unavailable entries have no videoId (or no title).
        val videoId = renderer.string("videoId")
            ?: renderer.obj("navigationEndpoint")?.obj("watchEndpoint")?.string("videoId")
            ?: return null
        val title = renderer.obj("title")?.text()?.takeIf { it.isNotBlank() } ?: return null
        val author = renderer.obj("longBylineText")?.text()
            ?: renderer.obj("shortBylineText")?.text()
        val duration = renderer.obj("lengthText")?.text()?.takeIf(::looksLikeDuration)
        return SearchItem(
            id = videoId,
            title = title,
            artists = author.orEmpty(),
            album = null,
            duration = duration,
            thumbnailUrl = renderer.obj("thumbnail")?.array("thumbnails")?.lastOrNull()?.objectOrNull()?.string("url"),
            explicit = false,
        )
    }

    // MARK: browse (regular playlists)

    fun parseBrowse(jsonText: String): PlaylistPage {
        val root = parseRoot(jsonText)
        val sectionContents = root
            .obj("contents")
            ?.obj("twoColumnBrowseResultsRenderer")
            ?.array("tabs")
            ?.firstOrNull()?.objectOrNull()
            ?.obj("tabRenderer")
            ?.obj("content")
            ?.obj("sectionListRenderer")
            ?.array("contents")
            .orEmpty()
            .mapNotNull { it.objectOrNull() }

        val entries = sectionContents.flatMap { section ->
            section.obj("itemSectionRenderer")?.array("contents").orEmpty() +
                // Older layout: itemSectionRenderer → playlistVideoListRenderer → contents.
                section.obj("itemSectionRenderer")?.array("contents").orEmpty()
                    .mapNotNull { it.objectOrNull()?.obj("playlistVideoListRenderer")?.array("contents") }
                    .flatten()
        }

        if (entries.isEmpty()) {
            throw PlaylistFetchException(alertText(root) ?: "This playlist is empty or private.")
        }

        return PlaylistPage(
            title = browseTitle(root),
            author = browseAuthor(root),
            items = parseEntries(entries),
            continuation = continuationToken(entries),
            visitorData = visitorData(root),
        )
    }

    fun parseContinuation(jsonText: String): PlaylistPage {
        val root = parseRoot(jsonText)
        val entries = root.array("onResponseReceivedActions").orEmpty()
            .mapNotNull { action ->
                val obj = action.objectOrNull() ?: return@mapNotNull null
                (obj.obj("appendContinuationItemsAction") ?: obj.obj("reloadContinuationItemsCommand"))
                    ?.array("continuationItems")
            }
            .flatten()
        return PlaylistPage(
            title = null,
            author = null,
            items = parseEntries(entries),
            continuation = continuationToken(entries),
            visitorData = visitorData(root),
        )
    }

    private fun parseEntries(entries: List<JsonElement>): List<SearchItem> =
        entries.mapNotNull { entry ->
            val obj = entry.objectOrNull() ?: return@mapNotNull null
            obj.obj("lockupViewModel")?.let(::parseLockup)
                ?: obj.obj("playlistVideoRenderer")?.let(::parsePlaylistVideo)
        }

    private fun parseLockup(lockup: JsonObject): SearchItem? {
        if (lockup.string("contentType")?.let { it != "LOCKUP_CONTENT_TYPE_VIDEO" } == true) return null
        val videoId = lockup.string("contentId") ?: return null
        val metadata = lockup.obj("metadata")?.obj("lockupMetadataViewModel") ?: return null
        val title = metadata.obj("title")?.string("content")?.takeIf { it.isNotBlank() } ?: return null
        val rows = metadata
            .obj("metadata")
            ?.obj("contentMetadataViewModel")
            ?.array("metadataRows")
            .orEmpty()
            .mapNotNull { it.objectOrNull() }
        val author = rows.firstOrNull()
            ?.array("metadataParts")
            ?.firstOrNull()?.objectOrNull()
            ?.obj("text")
            ?.string("content")
        val image = lockup.obj("contentImage")?.obj("thumbnailViewModel")
        val thumbnail = image?.obj("image")?.array("sources")?.lastOrNull()?.objectOrNull()?.string("url")
        val duration = image?.array("overlays").orEmpty()
            .mapNotNull { it.objectOrNull()?.obj("thumbnailBottomOverlayViewModel") ?: it.objectOrNull()?.obj("thumbnailOverlayBadgeViewModel") }
            .flatMap { it.array("badges").orEmpty() + it.array("thumbnailBadges").orEmpty() }
            .mapNotNull { it.objectOrNull()?.obj("thumbnailBadgeViewModel")?.string("text") }
            .firstOrNull(::looksLikeDuration)
        return SearchItem(
            id = videoId,
            title = title,
            artists = author.orEmpty(),
            album = null,
            duration = duration,
            thumbnailUrl = thumbnail,
            explicit = false,
        )
    }

    private fun parsePlaylistVideo(renderer: JsonObject): SearchItem? {
        // Deleted / private entries have no `isPlayable` (or false) and no byline.
        if (renderer["isPlayable"]?.let { (it as? JsonPrimitive)?.contentOrNull } == "false") return null
        val videoId = renderer.string("videoId") ?: return null
        val title = renderer.obj("title")?.text()?.takeIf { it.isNotBlank() } ?: return null
        val author = renderer.obj("shortBylineText")?.text()
        val duration = renderer.obj("lengthText")?.text()?.takeIf(::looksLikeDuration)
        return SearchItem(
            id = videoId,
            title = title,
            artists = author.orEmpty(),
            album = null,
            duration = duration,
            thumbnailUrl = renderer.obj("thumbnail")?.array("thumbnails")?.lastOrNull()?.objectOrNull()?.string("url"),
            explicit = false,
        )
    }

    private fun continuationToken(entries: List<JsonElement>): String? =
        entries.firstNotNullOfOrNull { entry ->
            val obj = entry.objectOrNull() ?: return@firstNotNullOfOrNull null
            obj.obj("continuationItemViewModel")
                ?.obj("continuationCommand")
                ?.obj("innertubeCommand")
                ?.obj("continuationCommand")
                ?.string("token")
                ?: obj.obj("continuationItemRenderer")
                    ?.obj("continuationEndpoint")
                    ?.obj("continuationCommand")
                    ?.string("token")
        }

    private fun browseTitle(root: JsonObject): String? =
        root.obj("metadata")?.obj("playlistMetadataRenderer")?.string("title")
            ?: root.obj("header")?.obj("pageHeaderRenderer")?.string("pageTitle")
            ?: root.obj("header")?.obj("playlistHeaderRenderer")?.obj("title")?.text()
            ?: root.obj("microformat")?.obj("microformatDataRenderer")?.string("title")

    private fun browseAuthor(root: JsonObject): String? {
        val legacy = root.obj("header")?.obj("playlistHeaderRenderer")?.obj("ownerText")?.text()
        if (legacy != null) return legacy
        val byline = root.obj("header")
            ?.obj("pageHeaderRenderer")
            ?.obj("content")
            ?.obj("pageHeaderViewModel")
            ?.obj("metadata")
            ?.obj("contentMetadataViewModel")
            ?.array("metadataRows")
            ?.firstOrNull()?.objectOrNull()
            ?.array("metadataParts")
            ?.firstOrNull()?.objectOrNull()
            ?.let { part -> part.obj("avatarStack")?.obj("avatarStackViewModel")?.obj("text") ?: part.obj("text") }
            ?.string("content")
        return byline?.removePrefix("by ")?.takeIf { it.isNotBlank() }
    }

    // MARK: Helpers

    private fun parseRoot(jsonText: String): JsonObject =
        runCatching { json.parseToJsonElement(jsonText) }.getOrNull()?.objectOrNull()
            ?: throw PlaylistFetchException("Unexpected response from YouTube.")

    /** "This playlist does not exist.", "This playlist type is unviewable.", … */
    private fun alertText(root: JsonObject): String? =
        root.array("alerts").orEmpty()
            .mapNotNull { alert ->
                val obj = alert.objectOrNull() ?: return@mapNotNull null
                (obj.obj("alertRenderer") ?: obj.obj("alertWithButtonRenderer"))?.obj("text")?.text()
            }
            .firstOrNull { it.isNotBlank() }

    private fun visitorData(root: JsonObject): String? =
        root.obj("responseContext")?.string("visitorData")

    private fun looksLikeDuration(value: String): Boolean =
        value.isNotBlank() && value.all { it.isDigit() || it == ':' } && ':' in value

    /** `simpleText`, or the joined `runs[].text`. */
    private fun JsonObject.text(): String? {
        string("simpleText")?.let { return it }
        string("content")?.let { return it }
        val runs = array("runs") ?: return null
        return runs.mapNotNull { it.objectOrNull()?.string("text") }.joinToString("").takeIf { it.isNotBlank() }
    }

    private fun JsonElement.objectOrNull(): JsonObject? = this as? JsonObject

    private fun JsonObject.obj(name: String): JsonObject? = this[name]?.objectOrNull()

    private fun JsonObject.array(name: String): JsonArray? = this[name] as? JsonArray

    private fun JsonObject.string(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull
}
