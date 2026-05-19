package com.metrolist.shared.youtube

import io.ktor.client.HttpClient
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.header
import io.ktor.client.request.parameter
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.contentType
import io.ktor.serialization.kotlinx.json.json
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

class SearchService {
    private val client = YouTubeMusicSearchClient()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    fun search(
        query: String,
        onSuccess: (SearchResult) -> Unit,
        onFailure: (String) -> Unit,
    ) {
        val trimmedQuery = query.trim()
        if (trimmedQuery.isEmpty()) {
            onSuccess(SearchResult(query = trimmedQuery, items = emptyList()))
            return
        }

        scope.launch {
            try {
                onSuccess(client.searchSongs(trimmedQuery))
            } catch (throwable: Throwable) {
                onFailure(throwable.message ?: "Search failed")
            }
        }
    }

    fun close() {
        scope.cancel()
        client.close()
    }
}

internal class YouTubeMusicSearchClient {
    private val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
        encodeDefaults = true
    }

    private val httpClient = HttpClient(platformHttpClientEngine()) {
        expectSuccess = true

        install(ContentNegotiation) {
            json(json)
        }

        install(HttpTimeout) {
            requestTimeoutMillis = 60_000
            connectTimeoutMillis = 30_000
            socketTimeoutMillis = 60_000
        }
    }

    suspend fun searchSongs(query: String): SearchResult {
        val body = httpClient.post("${YouTubeMusicClient.API_URL_YOUTUBE_MUSIC}search") {
            contentType(ContentType.Application.Json)
            header("Accept", "application/json")
            header("Accept-Language", "en-US,en;q=0.9")
            header("Cache-Control", "no-cache")
            header("User-Agent", YouTubeMusicClient.WEB_REMIX_USER_AGENT)
            header("X-Goog-Api-Format-Version", "1")
            header("X-YouTube-Client-Name", YouTubeMusicClient.WEB_REMIX_CLIENT_ID)
            header("X-YouTube-Client-Version", YouTubeMusicClient.WEB_REMIX_CLIENT_VERSION)
            header("X-Origin", YouTubeMusicClient.ORIGIN_YOUTUBE_MUSIC)
            header("Referer", YouTubeMusicClient.REFERER_YOUTUBE_MUSIC)
            parameter("prettyPrint", false)
            setBody(SearchBody(query = query))
        }.bodyAsText()

        return SearchParser.parseSongs(query = query, jsonText = body)
    }

    fun close() {
        httpClient.close()
    }
}

private object YouTubeMusicClient {
    const val ORIGIN_YOUTUBE_MUSIC = "https://music.youtube.com"
    const val REFERER_YOUTUBE_MUSIC = "$ORIGIN_YOUTUBE_MUSIC/"
    const val API_URL_YOUTUBE_MUSIC = "$ORIGIN_YOUTUBE_MUSIC/youtubei/v1/"
    const val WEB_REMIX_CLIENT_ID = "67"
    const val WEB_REMIX_CLIENT_VERSION = "1.20260213.01.00"
    const val WEB_REMIX_USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    const val SONG_FILTER = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"
}

@Serializable
private data class SearchBody(
    val context: InnertubeContext = InnertubeContext(),
    val query: String,
    val params: String = YouTubeMusicClient.SONG_FILTER,
)

@Serializable
private data class InnertubeContext(
    val client: Client = Client(),
    val request: Request = Request(),
    val user: User = User(),
) {
    @Serializable
    data class Client(
        val clientName: String = "WEB_REMIX",
        val clientVersion: String = YouTubeMusicClient.WEB_REMIX_CLIENT_VERSION,
        val gl: String = "US",
        val hl: String = "en",
        val visitorData: String? = null,
    )

    @Serializable
    data class Request(
        val internalExperimentFlags: List<String> = emptyList(),
        val useSsl: Boolean = true,
    )

    @Serializable
    data class User(
        val lockedSafetyMode: Boolean = false,
        val onBehalfOfUser: String? = null,
    )
}
