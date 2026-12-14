package com.metrolist.shared.youtube

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

internal object PlaybackParser {
    private val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
    }

    fun parse(
        videoId: String,
        jsonText: String,
        sourceClient: String,
        streamUserAgent: String,
        requiresStreamPoToken: Boolean,
    ): PlaybackResolveResult {
        val response = json.decodeFromString<PlayerResponse>(jsonText)
        val status = response.playabilityStatus?.status

        if (status != null && status != "OK") {
            throw PlaybackResolveException(
                response.playabilityStatus.reason
                    ?: response.playabilityStatus.messages.firstOrNull()
                    ?: "Playback is not available: $status",
            )
        }

        val formats = response.streamingData?.adaptiveFormats.orEmpty()
        // When we have PoToken + sig timestamp, the server accepts signatureCipher formats
        // and we descramble them in Swift via JavaScriptCore. Otherwise we still require
        // a direct URL.
        val format = if (requiresStreamPoToken) {
            selectBestAudioFormat(formats)
        } else {
            selectBestDirectAudioFormat(formats)
        } ?: throw missingDirectAudioError(formats)
        val details = response.videoDetails
        val streamUrl = format.url.orEmpty()
        val needsNTransform = requiresStreamPoToken && streamUrl.let {
            it.contains("&n=") || it.contains("?n=")
        }

        return PlaybackResolveResult(
            videoId = details?.videoId ?: videoId,
            title = details?.title,
            author = details?.author,
            durationText = details?.lengthSeconds?.toLongOrNull()?.let(::formatDurationSeconds),
            streamUrl = streamUrl,
            signatureCipher = format.signatureCipher?.takeIf { it.isNotBlank() }
                ?: format.cipher?.takeIf { it.isNotBlank() },
            mimeType = format.mimeType.orEmpty(),
            bitrateText = format.displayBitrate(),
            contentLengthText = format.contentLength?.takeIf { it.isNotBlank() },
            expiresInSecondsText = response.streamingData?.expiresInSeconds?.takeIf { it.isNotBlank() },
            audioQuality = format.audioQuality,
            sourceClient = sourceClient,
            streamUserAgent = streamUserAgent,
            requiresStreamPoToken = requiresStreamPoToken,
            requiresNTransform = needsNTransform,
        )
    }

    /**
     * Parse a player response for its HLS manifest. HLS segments from the IOS client
     * are served without the per-IP ~1 MB throttle that hits progressive URLs, need no
     * signature/n descrambling, and play natively in AVPlayer.
     */
    fun parseHls(
        videoId: String,
        jsonText: String,
        sourceClient: String,
        streamUserAgent: String,
    ): PlaybackResolveResult {
        val response = json.decodeFromString<PlayerResponse>(jsonText)
        val status = response.playabilityStatus?.status

        if (status != null && status != "OK") {
            throw PlaybackResolveException(
                response.playabilityStatus.reason
                    ?: response.playabilityStatus.messages.firstOrNull()
                    ?: "Playback is not available: $status",
            )
        }

        val manifestUrl = response.streamingData?.hlsManifestUrl?.takeIf { it.isNotBlank() }
            ?: throw PlaybackResolveException("No HLS manifest was returned for this track.")
        val details = response.videoDetails

        return PlaybackResolveResult(
            videoId = details?.videoId ?: videoId,
            title = details?.title,
            author = details?.author,
            durationText = details?.lengthSeconds?.toLongOrNull()?.let(::formatDurationSeconds),
            streamUrl = manifestUrl,
            signatureCipher = null,
            mimeType = HLS_MIME_TYPE,
            bitrateText = "HLS",
            contentLengthText = null,
            expiresInSecondsText = response.streamingData.expiresInSeconds?.takeIf { it.isNotBlank() },
            audioQuality = null,
            sourceClient = sourceClient,
            streamUserAgent = streamUserAgent,
            requiresStreamPoToken = false,
            requiresNTransform = false,
        )
    }

    const val HLS_MIME_TYPE = "application/x-mpegURL"

    fun selectBestDirectAudioFormat(formats: List<PlayerFormat>): PlayerFormat? =
        formats
            .filter { it.isDirectAudioFormat() }
            .maxWithOrNull(
                compareBy<PlayerFormat> { it.mimePreferenceScore() }
                    .thenBy { it.bitrate ?: 0 }
                    .thenBy { it.averageBitrate ?: 0 },
            )

    fun selectBestAudioFormat(formats: List<PlayerFormat>): PlayerFormat? =
        formats
            .filter { it.isAudioFormat() && (!it.url.isNullOrBlank() || it.hasCipher()) }
            .maxWithOrNull(
                compareBy<PlayerFormat> { it.mimePreferenceScore() }
                    .thenBy { it.bitrate ?: 0 }
                    .thenBy { it.averageBitrate ?: 0 },
            )

    private fun missingDirectAudioError(formats: List<PlayerFormat>): PlaybackResolveException {
        val hasCipherAudio = formats.any { it.isAudioFormat() && it.hasCipher() }
        val message = if (hasCipherAudio) {
            "Audio stream needs cipher/n-transform handling before playback. This is the next porting step."
        } else {
            "No playable audio stream was returned for this track."
        }

        return PlaybackResolveException(message)
    }

    private fun PlayerFormat.isDirectAudioFormat(): Boolean =
        isAudioFormat() && !url.isNullOrBlank()

    private fun PlayerFormat.isAudioFormat(): Boolean =
        width == null &&
            height == null &&
            mimeType?.startsWith("audio/", ignoreCase = true) == true &&
            audioTrack?.isAutoDubbed != true

    private fun PlayerFormat.hasCipher(): Boolean =
        !signatureCipher.isNullOrBlank() || !cipher.isNullOrBlank()

    private fun PlayerFormat.mimePreferenceScore(): Int =
        when {
            mimeType?.startsWith("audio/mp4", ignoreCase = true) == true -> 2
            mimeType?.startsWith("audio/webm", ignoreCase = true) == true -> 1
            else -> 0
        }

    private fun PlayerFormat.displayBitrate(): String =
        averageBitrate
            ?.takeIf { it > 0 }
            ?.let { "${it / 1000} kbps" }
            ?: bitrate
                ?.takeIf { it > 0 }
                ?.let { "${it / 1000} kbps" }
            ?: "Unknown bitrate"

    private fun formatDurationSeconds(seconds: Long): String {
        val hours = seconds / 3600
        val minutes = (seconds % 3600) / 60
        val remainingSeconds = seconds % 60

        return if (hours > 0) {
            "$hours:${minutes.pad2()}:${remainingSeconds.pad2()}"
        } else {
            "$minutes:${remainingSeconds.pad2()}"
        }
    }

    private fun Long.pad2(): String = toString().padStart(length = 2, padChar = '0')
}

@Serializable
internal data class PlayerResponse(
    val playabilityStatus: PlayabilityStatus? = null,
    val streamingData: StreamingData? = null,
    val videoDetails: VideoDetails? = null,
)

@Serializable
internal data class PlayabilityStatus(
    val status: String? = null,
    val reason: String? = null,
    val messages: List<String> = emptyList(),
)

@Serializable
internal data class StreamingData(
    val expiresInSeconds: String? = null,
    val hlsManifestUrl: String? = null,
    val adaptiveFormats: List<PlayerFormat> = emptyList(),
)

@Serializable
internal data class PlayerFormat(
    val itag: Int? = null,
    val url: String? = null,
    val mimeType: String? = null,
    val bitrate: Int? = null,
    val averageBitrate: Int? = null,
    val contentLength: String? = null,
    val quality: String? = null,
    val audioQuality: String? = null,
    val approxDurationMs: String? = null,
    val audioSampleRate: String? = null,
    val audioChannels: Int? = null,
    val width: Int? = null,
    val height: Int? = null,
    val signatureCipher: String? = null,
    val cipher: String? = null,
    val audioTrack: AudioTrack? = null,
)

@Serializable
internal data class AudioTrack(
    val audioIsDefault: Boolean? = null,
    val displayName: String? = null,
    val id: String? = null,
    val isAutoDubbed: Boolean? = null,
)

@Serializable
internal data class VideoDetails(
    val videoId: String? = null,
    val title: String? = null,
    val author: String? = null,
    val lengthSeconds: String? = null,
)
