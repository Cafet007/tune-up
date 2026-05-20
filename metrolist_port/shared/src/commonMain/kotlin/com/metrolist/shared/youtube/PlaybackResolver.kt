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

class PlaybackResolverService {
    private val client = YouTubeMusicPlaybackClient()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    fun resolve(
        videoId: String,
        onSuccess: (PlaybackResolveResult) -> Unit,
        onFailure: (String) -> Unit,
    ) {
        val trimmedVideoId = videoId.trim()
        if (trimmedVideoId.isEmpty()) {
            onFailure("Missing video id")
            return
        }

        scope.launch {
            try {
                onSuccess(client.resolve(trimmedVideoId))
            } catch (throwable: Throwable) {
                onFailure(throwable.message ?: "Playback resolve failed")
            }
        }
    }

    fun close() {
        scope.cancel()
        client.close()
    }
}

internal class YouTubeMusicPlaybackClient {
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

    suspend fun resolve(videoId: String): PlaybackResolveResult {
        val body = httpClient.post("${YouTubeMusicConfig.API_URL_YOUTUBE_MUSIC}player") {
            contentType(ContentType.Application.Json)
            header("Accept", "application/json")
            header("Accept-Language", "en-US,en;q=0.9")
            header("Cache-Control", "no-cache")
            header("Origin", YouTubeMusicConfig.ORIGIN_YOUTUBE_MUSIC)
            header("User-Agent", YouTubeMusicConfig.WEB_REMIX_USER_AGENT)
            header("X-Goog-Api-Format-Version", "1")
            header("X-YouTube-Client-Name", YouTubeMusicConfig.WEB_REMIX_CLIENT_ID)
            header("X-YouTube-Client-Version", YouTubeMusicConfig.WEB_REMIX_CLIENT_VERSION)
            header("X-Origin", YouTubeMusicConfig.ORIGIN_YOUTUBE_MUSIC)
            header("Referer", YouTubeMusicConfig.REFERER_YOUTUBE_MUSIC)
            parameter("prettyPrint", false)
            setBody(PlayerBody(videoId = videoId))
        }.bodyAsText()

        return PlaybackParser.parse(videoId = videoId, jsonText = body)
    }

    fun close() {
        httpClient.close()
    }
}

@Serializable
private data class PlayerBody(
    val context: InnertubeContext = InnertubeContext(),
    val videoId: String,
    val playlistId: String? = null,
    val contentCheckOk: Boolean = true,
    val racyCheckOk: Boolean = true,
)
