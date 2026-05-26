package com.metrolist.shared.youtube

data class PlaybackResolveResult(
    val videoId: String,
    val title: String?,
    val author: String?,
    val durationText: String?,
    val streamUrl: String,
    val signatureCipher: String?,
    val mimeType: String,
    val bitrateText: String,
    val contentLengthText: String?,
    val expiresInSecondsText: String?,
    val audioQuality: String?,
    val sourceClient: String,
    val streamUserAgent: String,
    val requiresStreamPoToken: Boolean,
    val requiresNTransform: Boolean,
)

class PlaybackResolveException(
    message: String,
) : Exception(message)
