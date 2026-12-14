package com.metrolist.shared.youtube

import io.ktor.client.HttpClient
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.get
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

    /**
     * Resolve an HLS manifest via the IOS InnerTube client. This is the primary playback
     * path: AVPlayer plays it natively (including in the background) and it needs no
     * PoToken or cipher work.
     */
    fun resolveHls(
        videoId: String,
        onSuccess: (PlaybackResolveResult) -> Unit,
        onFailure: (String) -> Unit,
        onLog: (String) -> Unit = {},
    ) {
        val trimmedVideoId = videoId.trim()
        if (trimmedVideoId.isEmpty()) {
            onFailure("Missing video id")
            return
        }

        scope.launch {
            try {
                onSuccess(client.resolveHls(trimmedVideoId, onLog))
            } catch (throwable: Throwable) {
                onFailure(throwable.message ?: "HLS resolve failed")
            }
        }
    }

    /**
     * Resolve a direct, downloadable audio file URL (best `audio/mp4`, usually itag 140
     * AAC 128 kbps) via the VISIONOS client. These URLs aren't throttled, so the whole
     * file can be fetched with sequential Range requests and saved as a playable .m4a.
     */
    fun resolveDownload(
        videoId: String,
        onSuccess: (PlaybackResolveResult) -> Unit,
        onFailure: (String) -> Unit,
        onLog: (String) -> Unit = {},
    ) {
        val trimmedVideoId = videoId.trim()
        if (trimmedVideoId.isEmpty()) {
            onFailure("Missing video id")
            return
        }

        scope.launch {
            try {
                onSuccess(client.resolveDownload(trimmedVideoId, onLog))
            } catch (throwable: Throwable) {
                onFailure(throwable.message ?: "Download resolve failed")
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

    suspend fun resolveHls(
        videoId: String,
        onLog: (String) -> Unit = {},
    ): PlaybackResolveResult {
        val failures = mutableListOf<String>()
        val visitorData = try {
            visitorData()
        } catch (throwable: Throwable) {
            onLog("visitor data fetch failed: ${throwable.message}")
            null
        }

        for (client in hlsClients) {
            if (client.requiresVisitorData && visitorData == null) {
                onLog("hls skip client=${client.displayName}: no visitor data")
                continue
            }
            try {
                onLog("hls trying client=${client.displayName}")
                val body = fetchPlayerResponse(
                    videoId = videoId,
                    client = client,
                    visitorData = visitorData.takeIf { client.requiresVisitorData },
                )
                val result = PlaybackParser.parseHls(
                    videoId = videoId,
                    jsonText = body,
                    sourceClient = client.displayName,
                    streamUserAgent = client.userAgent,
                )
                onLog("hls ✓ client=${client.displayName}")
                return result
            } catch (throwable: Throwable) {
                val message = throwable.message ?: throwable::class.simpleName ?: "failed"
                onLog("hls ✗ client=${client.displayName}: $message")
                failures += "${client.displayName}: $message"
            }
        }

        throw PlaybackResolveException(
            failures.lastOrNull() ?: "HLS resolve failed for all clients",
        )
    }

    suspend fun resolveDownload(
        videoId: String,
        onLog: (String) -> Unit = {},
    ): PlaybackResolveResult {
        val visitorData = visitorData()
        onLog("download resolving via ${visionOsClient.displayName}")
        val body = fetchPlayerResponse(
            videoId = videoId,
            client = visionOsClient,
            visitorData = visitorData,
        )
        return PlaybackParser.parse(
            videoId = videoId,
            jsonText = body,
            sourceClient = visionOsClient.displayName,
            streamUserAgent = visionOsClient.userAgent,
            requiresStreamPoToken = false,
        )
    }

    private var cachedVisitorData: String? = null

    /**
     * Anonymous visitor ID from the youtube.com homepage config. Clients such as VISIONOS
     * answer "Sign in to confirm you're not a bot" without one. Cached for the session.
     */
    private suspend fun visitorData(): String {
        cachedVisitorData?.let { return it }
        val html = httpClient.get(YouTubeMusicConfig.ORIGIN_YOUTUBE + "/") {
            header("User-Agent", VISITOR_PAGE_USER_AGENT)
            header("Accept-Language", "en-US,en;q=0.9")
        }.bodyAsText()
        val value = Regex("\"VISITOR_DATA\":\"([^\"]+)\"").find(html)?.groupValues?.get(1)
            ?: throw PlaybackResolveException("VISITOR_DATA not found on youtube.com")
        cachedVisitorData = value
        return value
    }

    private suspend fun fetchPlayerResponse(
        videoId: String,
        client: PlaybackClient,
        webContext: WebClientContext? = null,
        visitorData: String? = webContext?.visitorData,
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
            visitorData?.let { header("X-Goog-Visitor-Id", it) }
            parameter("prettyPrint", false)
            setBody(
                PlayerBody(
                    context = InnertubeContext(
                        client = client.toContextClient(visitorData = visitorData),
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

private const val VISITOR_PAGE_USER_AGENT =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

/**
 * yt-dlp's current default JS-less client (Dec 2026). With visitor data it returns an HLS
 * manifest for videos where the IOS client returns none.
 */
private val visionOsClient = PlaybackClient(
    displayName = "visionOS",
    clientName = "VISIONOS",
    clientVersion = "1.02",
    clientId = "101",
    userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
    osName = "visionOS",
    osVersion = "26.5.23O471",
    deviceMake = "Apple",
    deviceModel = "RealityDevice17,1",
    apiBaseUrl = YouTubeMusicConfig.API_URL_YOUTUBE_WEB,
    sendUserAgentInContext = true,
    requiresVisitorData = true,
)

/** Clients tried, in order, for an HLS manifest. */
private val hlsClients: List<PlaybackClient>
    get() = listOf(visionOsClient) + playbackClients.filter { it.clientName == "IOS" }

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
    val sendUserAgentInContext: Boolean = false,
    val requiresVisitorData: Boolean = false,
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
            userAgent = userAgent.takeIf { sendUserAgentInContext },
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
