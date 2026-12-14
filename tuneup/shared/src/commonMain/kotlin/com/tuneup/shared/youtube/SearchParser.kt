package com.tuneup.shared.youtube

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

internal object SearchParser {
    private val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    }

    fun parseSongs(
        query: String,
        jsonText: String,
    ): SearchResult {
        val root = try {
            json.parseToJsonElement(jsonText).objectOrNull()
        } catch (error: Exception) {
            // Not JSON: a region-block page is plain HTML/text.
            detectUnavailablePlainText(jsonText)
            throw error
        } ?: return SearchResult(query = query, items = emptyList())

        // Try YouTube WEB structure first; fall back to YouTube Music structure.
        val items = parseWebStructure(root).ifEmpty { parseMusicStructure(root) }
        // Only an empty result can be a region block: checking first made any song whose
        // title says "not available in your country" turn the whole search into an error.
        if (items.isEmpty()) {
            detectUnavailablePlainText(jsonText)
            detectUnavailableMessage(root)
        }
        return SearchResult(query = query, items = items.distinctBy { it.id })
    }

    // YouTube (www.youtube.com): twoColumnSearchResultsRenderer → primaryContents
    //   → sectionListRenderer → contents[] → itemSectionRenderer → contents[] → videoRenderer
    private fun parseWebStructure(root: JsonObject): List<SearchItem> =
        root
            .obj("contents")
            ?.obj("twoColumnSearchResultsRenderer")
            ?.obj("primaryContents")
            ?.obj("sectionListRenderer")
            ?.array("contents")
            .orEmpty()
            .mapNotNull { it.objectOrNull()?.obj("itemSectionRenderer") }
            .flatMap { section ->
                section.array("contents").orEmpty()
                    .mapNotNull { it.objectOrNull()?.obj("videoRenderer") }
            }
            .mapNotNull(::parseVideoRenderer)

    private fun parseVideoRenderer(renderer: JsonObject): SearchItem? {
        val videoId = renderer.string("videoId") ?: return null
        val title = renderer.obj("title")
            ?.runsText()
            ?.takeIf { it.isNotBlank() }
            ?: return null
        val author = renderer.obj("ownerText")?.runsText()
            ?: renderer.obj("longBylineText")?.runsText()
            ?: renderer.obj("shortBylineText")?.runsText().orEmpty()
        val duration = renderer.obj("lengthText")?.let { it.string("simpleText") ?: it.runsText() }
            ?.takeIf { looksLikeDuration(it) }
        val thumbnail = renderer
            .obj("thumbnail")
            ?.array("thumbnails")
            ?.lastObject()
            ?.string("url")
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

    // YouTube Music (music.youtube.com) — kept for backwards compatibility.
    private fun parseMusicStructure(root: JsonObject): List<SearchItem> {
        val renderers = root
            .obj("contents")
            ?.obj("tabbedSearchResultsRenderer")
            ?.array("tabs")
            ?.firstObject()
            ?.obj("tabRenderer")
            ?.obj("content")
            ?.obj("sectionListRenderer")
            ?.array("contents")
            .orEmpty()
            .mapNotNull { it.objectOrNull()?.obj("musicShelfRenderer") }
            .flatMap { shelf ->
                shelf.array("contents").orEmpty()
                    .mapNotNull { it.objectOrNull()?.obj("musicResponsiveListItemRenderer") }
            }
        return renderers.mapNotNull(::parseMusicSong)
    }

    private fun parseMusicSong(renderer: JsonObject): SearchItem? {
        val videoId = renderer
            .obj("playlistItemData")
            ?.string("videoId")
            ?: renderer
                .obj("navigationEndpoint")
                ?.obj("watchEndpoint")
                ?.string("videoId")
            ?: return null

        val title = renderer.flexColumnText(index = 0).firstOrNull().orEmpty()
        if (title.isBlank()) return null

        val subtitleParts = renderer.flexColumnText(index = 1)
            .map { it.trim() }
            .filterNot { it == "•" || it == "·" }
            .filter { it.isNotBlank() }

        val artists = subtitleParts.firstOrNull().orEmpty()
        val duration = subtitleParts.lastOrNull()?.takeIf(::looksLikeDuration)
        val album = subtitleParts
            .drop(1)
            .dropLast(if (duration == null) 0 else 1)
            .firstOrNull()

        return SearchItem(
            id = videoId,
            title = title,
            artists = artists,
            album = album,
            duration = duration,
            thumbnailUrl = renderer.thumbnailUrl(),
            explicit = renderer.isExplicit(),
        )
    }

    private fun JsonObject.runsText(): String? {
        val runs = array("runs") ?: return string("simpleText")
        val text = runs.mapNotNull { it.objectOrNull()?.string("text") }.joinToString(separator = "")
        return text.takeIf { it.isNotBlank() }
    }

    private fun JsonObject.flexColumnText(index: Int): List<String> =
        array("flexColumns")
            ?.getOrNull(index)
            ?.objectOrNull()
            ?.obj("musicResponsiveListItemFlexColumnRenderer")
            ?.obj("text")
            ?.array("runs")
            .orEmpty()
            .mapNotNull { it.objectOrNull()?.string("text") }

    private fun JsonObject.thumbnailUrl(): String? =
        obj("thumbnail")
            ?.obj("musicThumbnailRenderer")
            ?.obj("thumbnail")
            ?.array("thumbnails")
            ?.lastObject()
            ?.string("url")

    private fun JsonObject.isExplicit(): Boolean =
        array("badges").orEmpty().any { badge ->
            badge.objectOrNull()
                ?.obj("musicInlineBadgeRenderer")
                ?.obj("icon")
                ?.string("iconType") == "MUSIC_EXPLICIT_BADGE"
        }

    private fun looksLikeDuration(value: String): Boolean =
        value.isNotBlank() && value.all { it.isDigit() || it == ':' } && ':' in value

    private fun detectUnavailablePlainText(jsonText: String) {
        if (jsonText.contains("not available in your area", ignoreCase = true) ||
            jsonText.contains("not available in your country", ignoreCase = true)
        ) {
            throw SearchUnavailableException(regionUnavailableMessage)
        }
    }

    private fun detectUnavailableMessage(root: JsonObject) {
        val text = root.collectText().joinToString(separator = " ").lowercase()
        if (text.contains("not available in your area") ||
            text.contains("not available in your country") ||
            text.contains("youtube music is not available")
        ) {
            throw SearchUnavailableException(regionUnavailableMessage)
        }
    }

    private fun JsonElement.collectText(): List<String> =
        when (this) {
            is JsonArray -> flatMap { it.collectText() }
            is JsonObject -> buildList {
                string("text")?.let(::add)
                values.forEach { addAll(it.collectText()) }
            }
            else -> emptyList()
        }

    private fun JsonElement.objectOrNull(): JsonObject? = this as? JsonObject

    private fun JsonObject.obj(name: String): JsonObject? = this[name]?.objectOrNull()

    private fun JsonObject.array(name: String): JsonArray? = this[name] as? JsonArray

    private fun JsonArray.firstObject(): JsonObject? = firstOrNull()?.objectOrNull()

    private fun JsonArray.lastObject(): JsonObject? = lastOrNull()?.objectOrNull()

    private fun JsonObject.string(name: String): String? =
        (this[name] as? JsonPrimitive)?.contentOrNull

    @Suppress("unused")
    private fun JsonObject.boolean(name: String): Boolean? =
        this[name]?.jsonPrimitive?.booleanOrNull

    private const val regionUnavailableMessage =
        "YouTube is not available in this region. Turn on VPN and try again."
}
