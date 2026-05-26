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

data class WebClientContext(
    val visitorData: String,
    val playerRequestPoToken: String,
    val signatureTimestamp: Int,
)

class PlaybackResolverService {
    private val client = YouTubeMusicPlaybackClient()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    fun resolve(
        videoId: String,
        onSuccess: (PlaybackResolveResult) -> Unit,
        onFailure: (String) -> Unit,
        onLog: (String) -> Unit = {},
        visitorData: String? = null,
        playerRequestPoToken: String? = null,
        signatureTimestamp: Int = 0,
    ) {
        val trimmedVideoId = videoId.trim()
        if (trimmedVideoId.isEmpty()) {
            onFailure("Missing video id")
            return
        }

        val webContext = if (visitorData != null && playerRequestPoToken != null && signatureTimestamp > 0) {
            WebClientContext(visitorData, playerRequestPoToken, signatureTimestamp)
        } else {
            null
        }

        scope.launch {
            try {
                onSuccess(client.resolve(trimmedVideoId, webContext, onLog))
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

    suspend fun resolve(
        videoId: String,
        webContext: WebClientContext? = null,
        onLog: (String) -> Unit = {},
    ): PlaybackResolveResult {
        val failures = mutableListOf<String>()

        val clients = if (webContext != null) {
            // WEB_REMIX first when we have tokens; keep other clients as fallback if request fails.
            playbackClients.sortedByDescending { it.useWebPoToken }
        } else {
            playbackClients
        }

        for (client in clients) {
            try {
                onLog("resolver trying client=${client.displayName}")
                val body = fetchPlayerResponse(
                    videoId = videoId,
                    client = client,
                    webContext = webContext?.takeIf { client.useWebPoToken },
                )
                if (client.useWebPoToken) {
                    val preview = body.take(800).replace("\n", " ")
                    onLog("WEB response preview: $preview")
                }
                val result = PlaybackParser.parse(
                    videoId = videoId,
                    jsonText = body,
                    sourceClient = client.displayName,
                    streamUserAgent = client.userAgent,
                    requiresStreamPoToken = client.useWebPoToken,
                )
                onLog("resolver ✓ client=${client.displayName}")
                return result
            } catch (throwable: Throwable) {
                val message = throwable.message ?: throwable::class.simpleName ?: "failed"
                onLog("resolver ✗ client=${client.displayName}: $message")
                failures += "${client.displayName}: $message"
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
        webContext: WebClientContext? = null,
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
            webContext?.let { header("X-Goog-Visitor-Id", it.visitorData) }
            parameter("prettyPrint", false)
            setBody(
                PlayerBody(
                    context = InnertubeContext(
                        client = client.toContextClient(visitorData = webContext?.visitorData),
                    ),
                    videoId = videoId,
                    playbackContext = webContext?.let {
                        PlaybackContext(
                            contentPlaybackContext = ContentPlaybackContext(
                                signatureTimestamp = it.signatureTimestamp,
                            ),
                        )
                    },
                    serviceIntegrityDimensions = webContext?.let {
                        ServiceIntegrityDimensions(poToken = it.playerRequestPoToken)
                    },
                ),
            )
        }.bodyAsText()

    fun close() {
        httpClient.close()
    }
}

private val playbackClients = listOf(
    PlaybackClient(
        displayName = "Android No SDK",
        clientName = "ANDROID",
        clientVersion = "21.03.38",
        clientId = "3",
        userAgent = "com.google.android.youtube/21.03.38 (Linux; U; Android 14) gzip",
    ),
    PlaybackClient(
        displayName = "Android VR 1.43",
        clientName = "ANDROID_VR",
        clientVersion = "1.43.32",
        clientId = "28",
        userAgent = "com.google.android.apps.youtube.vr.oculus/1.43.32 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/107.0.5284.2)",
        osName = "Android",
        osVersion = "12",
        deviceMake = "Oculus",
        deviceModel = "Quest 3",
        androidSdkVersion = "32",
    ),
    PlaybackClient(
        displayName = "Android VR 1.61",
        clientName = "ANDROID_VR",
        clientVersion = "1.61.48",
        clientId = "28",
        userAgent = "com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)",
        osName = "Android",
        osVersion = "12",
        deviceMake = "Oculus",
        deviceModel = "Quest 3",
        androidSdkVersion = "32",
    ),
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
        displayName = "YouTube Web",
        clientName = "WEB",
        clientVersion = YouTubeMusicConfig.WEB_CLIENT_VERSION,
        clientId = YouTubeMusicConfig.WEB_CLIENT_ID,
        userAgent = YouTubeMusicConfig.WEB_REMIX_USER_AGENT,
        apiBaseUrl = YouTubeMusicConfig.API_URL_YOUTUBE_WEB,
        origin = YouTubeMusicConfig.ORIGIN_YOUTUBE,
        referer = YouTubeMusicConfig.REFERER_YOUTUBE,
        useWebPoToken = true,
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
    val useWebPoToken: Boolean = false,
) {
    fun toContextClient(visitorData: String? = null): InnertubeContext.Client =
        InnertubeContext.Client(
            clientName = clientName,
            clientVersion = clientVersion,
            osName = osName,
            osVersion = osVersion,
            deviceMake = deviceMake,
            deviceModel = deviceModel,
            androidSdkVersion = androidSdkVersion,
            visitorData = visitorData,
        )
}

@Serializable
private data class PlayerBody(
    val context: InnertubeContext = InnertubeContext(),
    val videoId: String,
    val playlistId: String? = null,
    val playbackContext: PlaybackContext? = null,
    val serviceIntegrityDimensions: ServiceIntegrityDimensions? = null,
    val contentCheckOk: Boolean = true,
    val racyCheckOk: Boolean = true,
)

@Serializable
private data class PlaybackContext(
    val contentPlaybackContext: ContentPlaybackContext,
)

@Serializable
private data class ContentPlaybackContext(
    val signatureTimestamp: Int,
)

@Serializable
private data class ServiceIntegrityDimensions(
    val poToken: String,
)
