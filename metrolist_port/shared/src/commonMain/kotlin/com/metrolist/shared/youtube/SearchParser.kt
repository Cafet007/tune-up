package com.metrolist.shared.youtube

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
        detectUnavailablePlainText(jsonText)

        val root = json.parseToJsonElement(jsonText).objectOrNull()
            ?: return SearchResult(query = query, items = emptyList())
        detectUnavailableMessage(root)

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

        return SearchResult(
            query = query,
            items = renderers.mapNotNull(::parseSong).distinctBy { it.id },
        )
    }

    private fun parseSong(renderer: JsonObject): SearchItem? {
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
        "YouTube Music is not available in this region. Turn on VPN and try again."
}
