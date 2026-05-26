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
        val body = httpClient.post("${YouTubeMusicConfig.API_URL_YOUTUBE_WEB}search") {
            contentType(ContentType.Application.Json)
            header("Accept", "application/json")
            header("Accept-Language", "en-US,en;q=0.9")
            header("Cache-Control", "no-cache")
            header("User-Agent", YouTubeMusicConfig.WEB_REMIX_USER_AGENT)
            header("X-Goog-Api-Format-Version", "1")
            header("X-YouTube-Client-Name", YouTubeMusicConfig.WEB_CLIENT_ID)
            header("X-YouTube-Client-Version", YouTubeMusicConfig.WEB_CLIENT_VERSION)
            header("X-Origin", YouTubeMusicConfig.ORIGIN_YOUTUBE)
            header("Referer", YouTubeMusicConfig.REFERER_YOUTUBE)
            parameter("prettyPrint", false)
            // "EgIQAQ%3D%3D" filters search results to videos only.
            setBody(
                SearchBody(
                    context = InnertubeContext(
                        client = InnertubeContext.Client(
                            clientName = "WEB",
                            clientVersion = YouTubeMusicConfig.WEB_CLIENT_VERSION,
                        ),
                    ),
                    query = query,
                    params = "EgIQAQ%3D%3D",
                ),
            )
        }.bodyAsText()

        return SearchParser.parseSongs(query = query, jsonText = body)
    }

    fun close() {
        httpClient.close()
    }
}

@Serializable
private data class SearchBody(
    val context: InnertubeContext = InnertubeContext(),
    val query: String,
    val params: String? = null,
)
