package com.metrolist.shared.youtube

import kotlinx.serialization.Serializable

internal object YouTubeMusicConfig {
    const val ORIGIN_YOUTUBE_MUSIC = "https://music.youtube.com"
    const val REFERER_YOUTUBE_MUSIC = "$ORIGIN_YOUTUBE_MUSIC/"
    const val API_URL_YOUTUBE_MUSIC = "$ORIGIN_YOUTUBE_MUSIC/youtubei/v1/"
    const val API_URL_YOUTUBE = "https://youtubei.googleapis.com/youtubei/v1/"
    const val WEB_REMIX_CLIENT_ID = "67"
    const val WEB_REMIX_CLIENT_VERSION = "1.20260213.01.00"
    const val WEB_REMIX_USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"

    // Regular YouTube (not YouTube Music) — used when the user's region blocks music.youtube.com.
    const val ORIGIN_YOUTUBE = "https://www.youtube.com"
    const val REFERER_YOUTUBE = "$ORIGIN_YOUTUBE/"
    const val API_URL_YOUTUBE_WEB = "$ORIGIN_YOUTUBE/youtubei/v1/"
    const val WEB_CLIENT_ID = "1"
    const val WEB_CLIENT_VERSION = "2.20260213.00.00"
}

@Serializable
internal data class InnertubeContext(
    val client: Client = Client(),
    val request: Request = Request(),
    val user: User = User(),
) {
    @Serializable
    data class Client(
        val clientName: String = "WEB_REMIX",
        val clientVersion: String = YouTubeMusicConfig.WEB_REMIX_CLIENT_VERSION,
        val gl: String = "US",
        val hl: String = "en",
        val visitorData: String? = null,
        val osName: String? = null,
        val osVersion: String? = null,
        val deviceMake: String? = null,
        val deviceModel: String? = null,
        val androidSdkVersion: String? = null,
        val userAgent: String? = null,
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
