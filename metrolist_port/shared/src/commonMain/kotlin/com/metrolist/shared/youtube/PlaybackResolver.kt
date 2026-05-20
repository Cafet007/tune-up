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
        val failures = mutableListOf<String>()

        for (client in playbackClients) {
            try {
                val body = fetchPlayerResponse(videoId = videoId, client = client)
                return PlaybackParser.parse(
                    videoId = videoId,
                    jsonText = body,
                    sourceClient = client.displayName,
                )
            } catch (throwable: Throwable) {
                failures += "${client.displayName}: ${throwable.message ?: "failed"}"
            }
        }

        throw PlaybackResolveException(
            failures.lastOrNull()
                ?: "Playback resolve failed for all clients",
        )
    }

    private suspend fun fetchPlayerResponse(
        videoId: String,
        client: PlaybackClient,
    ): String =
        httpClient.post("${client.apiBaseUrl}player") {
            contentType(ContentType.Application.Json)
            header("Accept", "application/json")
            header("Accept-Language", "en-US,en;q=0.9")
            header("Cache-Control", "no-cache")
            header("User-Agent", client.userAgent)
            header("X-Goog-Api-Format-Version", "1")
            header("X-YouTube-Client-Name", client.clientId)
            header("X-YouTube-Client-Version", client.clientVersion)
            client.origin?.let { origin ->
                header("Origin", origin)
                header("X-Origin", origin)
            }
            client.referer?.let { header("Referer", it) }
            parameter("prettyPrint", false)
            setBody(
                PlayerBody(
                    context = InnertubeContext(client = client.toContextClient()),
                    videoId = videoId,
                ),
            )
        }.bodyAsText()

    fun close() {
        httpClient.close()
    }
}

private val playbackClients = listOf(
    PlaybackClient(
        displayName = "iOS",
        clientName = "IOS",
        clientVersion = "21.03.1",
        clientId = "5",
        userAgent = "com.google.ios.youtube/21.03.1 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X;)",
        osName = "iOS",
        osVersion = "18.2.22C152",
    ),
    PlaybackClient(
        displayName = "iPadOS",
        clientName = "IOS",
        clientVersion = "21.03.3",
        clientId = "5",
        userAgent = "com.google.ios.youtube/21.03.3 (iPad7,6; U; CPU iPadOS 17_7_10 like Mac OS X; en-US)",
        osName = "iPadOS",
        osVersion = "17.7.10.21H450",
        deviceMake = "Apple",
        deviceModel = "iPad7,6",
    ),
    PlaybackClient(
        displayName = "YouTube Music Web",
        clientName = "WEB_REMIX",
        clientVersion = YouTubeMusicConfig.WEB_REMIX_CLIENT_VERSION,
        clientId = YouTubeMusicConfig.WEB_REMIX_CLIENT_ID,
        userAgent = YouTubeMusicConfig.WEB_REMIX_USER_AGENT,
        apiBaseUrl = YouTubeMusicConfig.API_URL_YOUTUBE_MUSIC,
        origin = YouTubeMusicConfig.ORIGIN_YOUTUBE_MUSIC,
        referer = YouTubeMusicConfig.REFERER_YOUTUBE_MUSIC,
    ),
)

private data class PlaybackClient(
    val displayName: String,
    val clientName: String,
    val clientVersion: String,
    val clientId: String,
    val userAgent: String,
    val apiBaseUrl: String = YouTubeMusicConfig.API_URL_YOUTUBE,
    val origin: String? = null,
    val referer: String? = null,
    val osName: String? = null,
    val osVersion: String? = null,
    val deviceMake: String? = null,
    val deviceModel: String? = null,
    val androidSdkVersion: String? = null,
) {
    fun toContextClient(): InnertubeContext.Client =
        InnertubeContext.Client(
            clientName = clientName,
            clientVersion = clientVersion,
            osName = osName,
            osVersion = osVersion,
            deviceMake = deviceMake,
            deviceModel = deviceModel,
            androidSdkVersion = androidSdkVersion,
        )
}

@Serializable
private data class PlayerBody(
    val context: InnertubeContext = InnertubeContext(),
    val videoId: String,
    val playlistId: String? = null,
    val contentCheckOk: Boolean = true,
    val racyCheckOk: Boolean = true,
)
