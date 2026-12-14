package com.tuneup.shared.youtube

import io.ktor.client.HttpClient
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.ResponseException
import io.ktor.client.request.header
import io.ktor.client.request.parameter
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.content.TextContent
import io.ktor.http.ContentType
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Callback-style entry point for Swift (like `SearchService`). */
class PlaylistService {
    private val client = YouTubePlaylistClient()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** Parse `link` (any YouTube playlist URL or a bare list id) and fetch its songs. */
    fun fetch(
        link: String,
        onSuccess: (YouTubePlaylist) -> Unit,
        onFailure: (String) -> Unit,
        onLog: (String) -> Unit = {},
    ) {
        val parsed = PlaylistLinkParser.parse(link)
        if (parsed == null) {
            onFailure("That doesn't look like a YouTube playlist link.")
            return
        }
        scope.launch {
            try {
                onSuccess(client.fetch(parsed, onLog))
            } catch (throwable: Throwable) {
                onLog("playlist fetch failed: ${throwable.message}")
                onFailure(throwable.message ?: "Couldn't load the playlist.")
            }
        }
    }

    fun close() {
        scope.cancel()
        client.close()
    }
}

/** POSTs a JSON body to an InnerTube endpoint (`next`, `browse`) and returns the response text. */
internal fun interface InnertubeTransport {
    suspend fun post(endpoint: String, jsonBody: String, visitorData: String?): String
}

/**
 * Fetches playlists through InnerTube as the WEB client (the same client and headers
 * `YouTubeMusicSearchClient` uses; no sign-in or PoToken needed for public lists).
 *
 * - Mixes (`RD…`): `next` with `playlistId` and a seed `videoId`. YouTube returns the
 *   first ~25 songs of the (endless) mix.
 * - Everything else: `browse` with `VL<listId>`, then continuation tokens (100 per page).
 */
internal class YouTubePlaylistClient(
    private val transport: InnertubeTransport = KtorInnertubeTransport(),
    private val maxPages: Int = MAX_PAGES,
) {
    private val json = Json {
        encodeDefaults = true
        explicitNulls = false
    }

    suspend fun fetch(link: PlaylistLink, onLog: (String) -> Unit = {}): YouTubePlaylist =
        if (link.isMix) fetchMix(link, onLog) else fetchBrowse(link, onLog)

    private suspend fun fetchMix(link: PlaylistLink, onLog: (String) -> Unit): YouTubePlaylist {
        onLog("playlist next list=${link.listId} seed=${link.seedVideoId}")
        val body = json.encodeToString(
            NextBody.serializer(),
            NextBody(context = webContext(), playlistId = link.listId, videoId = link.seedVideoId),
        )
        val page = PlaylistParser.parseMix(transport.post("next", body, visitorData = null))
        if (page.items.isEmpty()) throw PlaylistFetchException("This mix has no playable songs.")
        return YouTubePlaylist(
            listId = link.listId,
            title = page.title ?: "YouTube Mix",
            author = page.author,
            isMix = true,
            items = page.items,
        )
    }

    private suspend fun fetchBrowse(link: PlaylistLink, onLog: (String) -> Unit): YouTubePlaylist {
        onLog("playlist browse list=${link.listId}")
        val first = try {
            PlaylistParser.parseBrowse(
                transport.post(
                    "browse",
                    json.encodeToString(BrowseBody.serializer(), BrowseBody(context = webContext(), browseId = "VL${link.listId}")),
                    visitorData = null,
                ),
            )
        } catch (error: PlaylistFetchException) {
            // YouTube Music's RDCLAK lists browse fine, but fall back to `next` for any RD id.
            if (link.listId.startsWith("RD")) {
                onLog("playlist browse failed (${error.message}); trying next")
                return fetchMix(link, onLog).copy(isMix = false)
            }
            throw error
        }

        val items = first.items.toMutableList()
        var continuation = first.continuation
        val visitorData = first.visitorData
        var pages = 1
        while (continuation != null && pages < maxPages) {
            onLog("playlist continuation page=${pages + 1} items=${items.size}")
            val page = PlaylistParser.parseContinuation(
                transport.post(
                    "browse",
                    json.encodeToString(
                        ContinuationBody.serializer(),
                        ContinuationBody(context = webContext(visitorData), continuation = continuation),
                    ),
                    visitorData = visitorData,
                ),
            )
            if (page.items.isEmpty() && page.continuation == continuation) break
            items += page.items
            continuation = page.continuation
            pages++
        }

        val unique = items.distinctBy { it.id }
        if (unique.isEmpty()) throw PlaylistFetchException("This playlist has no playable songs.")
        return YouTubePlaylist(
            listId = link.listId,
            title = first.title ?: "YouTube Playlist",
            author = first.author,
            isMix = false,
            items = unique,
        )
    }

    private fun webContext(visitorData: String? = null) = InnertubeContext(
        client = InnertubeContext.Client(
            clientName = "WEB",
            clientVersion = YouTubeMusicConfig.WEB_CLIENT_VERSION,
            visitorData = visitorData,
        ),
    )

    fun close() {
        (transport as? KtorInnertubeTransport)?.close()
    }

    companion object {
        /** 50 pages × 100 = 5,000 songs; YouTube caps playlists at 5,000. */
        const val MAX_PAGES = 50
    }
}

internal class KtorInnertubeTransport : InnertubeTransport {
    private val httpClient = HttpClient(platformHttpClientEngine()) {
        expectSuccess = true
        install(HttpTimeout) {
            requestTimeoutMillis = 60_000
            connectTimeoutMillis = 30_000
            socketTimeoutMillis = 60_000
        }
    }

    override suspend fun post(endpoint: String, jsonBody: String, visitorData: String?): String =
        try {
            httpClient.post("${YouTubeMusicConfig.API_URL_YOUTUBE_WEB}$endpoint") {
                header("Accept", "application/json")
                header("Accept-Language", "en-US,en;q=0.9")
                header("Cache-Control", "no-cache")
                header("User-Agent", YouTubeMusicConfig.WEB_REMIX_USER_AGENT)
                header("X-Goog-Api-Format-Version", "1")
                header("X-YouTube-Client-Name", YouTubeMusicConfig.WEB_CLIENT_ID)
                header("X-YouTube-Client-Version", YouTubeMusicConfig.WEB_CLIENT_VERSION)
                header("X-Origin", YouTubeMusicConfig.ORIGIN_YOUTUBE)
                header("Referer", YouTubeMusicConfig.REFERER_YOUTUBE)
                visitorData?.let { header("X-Goog-Visitor-Id", it) }
                parameter("prettyPrint", false)
                setBody(TextContent(jsonBody, ContentType.Application.Json))
            }.bodyAsText()
        } catch (error: ResponseException) {
            // An unknown or malformed list id is a 400 "Request contains an invalid argument".
            val status = error.response.status.value
            throw PlaylistFetchException(
                if (status in 400..404) "Playlist not found. Check the link and try again."
                else "YouTube returned an error (HTTP $status).",
            )
        }

    fun close() {
        httpClient.close()
    }
}

@Serializable
private data class NextBody(
    val context: InnertubeContext,
    val playlistId: String,
    val videoId: String? = null,
)

@Serializable
private data class BrowseBody(
    val context: InnertubeContext,
    val browseId: String,
)

@Serializable
private data class ContinuationBody(
    val context: InnertubeContext,
    val continuation: String,
)
