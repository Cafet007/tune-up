package com.metrolist.shared.youtube

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class PlaybackParserTest {
    @Test
    fun parsesHlsManifest() {
        val result = PlaybackParser.parseHls(
            videoId = "abc123",
            jsonText = hlsFixture,
            sourceClient = "iOS",
            streamUserAgent = "TestAgent",
        )

        assertEquals("abc123", result.videoId)
        assertEquals("One More Time", result.title)
        assertEquals("https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc", result.streamUrl)
        assertEquals(PlaybackParser.HLS_MIME_TYPE, result.mimeType)
        assertEquals("5:20", result.durationText)
        assertEquals(false, result.requiresNTransform)
    }

    @Test
    fun rejectsResponseWithoutHlsManifest() {
        assertFailsWith<PlaybackResolveException> {
            PlaybackParser.parseHls(
                videoId = "abc123",
                jsonText = directAudioFixture,
                sourceClient = "iOS",
                streamUserAgent = "TestAgent",
            )
        }
    }

    private val hlsFixture = """
    {
      "playabilityStatus": { "status": "OK" },
      "streamingData": {
        "expiresInSeconds": "21540",
        "hlsManifestUrl": "https://manifest.googlevideo.com/api/manifest/hls_variant/id/abc",
        "adaptiveFormats": []
      },
      "videoDetails": {
        "videoId": "abc123",
        "title": "One More Time",
        "author": "Daft Punk",
        "lengthSeconds": "320"
      }
    }
    """.trimIndent()

    @Test
    fun parsesBestDirectAudioFormat() {
        val result = PlaybackParser.parse(
            videoId = "abc123",
            jsonText = directAudioFixture,
            sourceClient = "iOS",
            streamUserAgent = "TestAgent",
            requiresStreamPoToken = false,
        )

        assertEquals("abc123", result.videoId)
        assertEquals("One More Time", result.title)
        assertEquals("Daft Punk", result.author)
        assertEquals("5:20", result.durationText)
        assertEquals("https://example.test/audio.m4a", result.streamUrl)
        assertEquals("audio/mp4; codecs=\"mp4a.40.2\"", result.mimeType)
        assertEquals("127 kbps", result.bitrateText)
        assertEquals("7654321", result.contentLengthText)
        assertEquals("21540", result.expiresInSecondsText)
        assertEquals("AUDIO_QUALITY_MEDIUM", result.audioQuality)
        assertEquals("iOS", result.sourceClient)
        assertEquals("TestAgent", result.streamUserAgent)
        assertEquals(false, result.requiresStreamPoToken)
        assertEquals(null, result.signatureCipher)
        assertEquals(false, result.requiresNTransform)
    }

    @Test
    fun reportsCipherRequirementWhenPoTokenUnavailable() {
        val error = assertFailsWith<PlaybackResolveException> {
            PlaybackParser.parse(
                videoId = "abc123",
                jsonText = cipherAudioFixture,
                sourceClient = "YouTube Music Web",
                streamUserAgent = "",
                requiresStreamPoToken = false,
            )
        }

        assertEquals(
            "Audio stream needs cipher/n-transform handling before playback. This is the next porting step.",
            error.message,
        )
    }

    @Test
    fun surfacesSignatureCipherWhenPoTokenAvailable() {
        val result = PlaybackParser.parse(
            videoId = "abc123",
            jsonText = cipherAudioFixture,
            sourceClient = "YouTube Music Web",
            streamUserAgent = "WebAgent",
            requiresStreamPoToken = true,
        )

        assertEquals(
            "s=encrypted&url=https%3A%2F%2Fexample.test%2Faudio.webm",
            result.signatureCipher,
        )
        assertEquals("", result.streamUrl)
        assertEquals(true, result.requiresStreamPoToken)
        assertEquals(false, result.requiresNTransform)
    }

    @Test
    fun reportsPlayabilityStatusReason() {
        val error = assertFailsWith<PlaybackResolveException> {
            PlaybackParser.parse(
                videoId = "abc123",
                jsonText = blockedFixture,
                sourceClient = "iOS",
                streamUserAgent = "",
                requiresStreamPoToken = false,
            )
        }

        assertEquals("This video is unavailable", error.message)
    }
}

private val directAudioFixture =
    """
    {
      "playabilityStatus": {
        "status": "OK"
      },
      "streamingData": {
        "expiresInSeconds": "21540",
        "adaptiveFormats": [
          {
            "itag": 137,
            "url": "https://example.test/video.mp4",
            "mimeType": "video/mp4; codecs=\"avc1\"",
            "bitrate": 4000000,
            "width": 1920,
            "height": 1080
          },
          {
            "itag": 140,
            "url": "https://example.test/audio.m4a",
            "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
            "bitrate": 129000,
            "averageBitrate": 127000,
            "contentLength": "7654321",
            "audioQuality": "AUDIO_QUALITY_MEDIUM"
          },
          {
            "itag": 251,
            "url": "https://example.test/audio.webm",
            "mimeType": "audio/webm; codecs=\"opus\"",
            "bitrate": 132000,
            "averageBitrate": 128000,
            "contentLength": "1234567",
            "audioQuality": "AUDIO_QUALITY_MEDIUM"
          }
        ]
      },
      "videoDetails": {
        "videoId": "abc123",
        "title": "One More Time",
        "author": "Daft Punk",
        "lengthSeconds": "320"
      }
    }
    """.trimIndent()

private val cipherAudioFixture =
    """
    {
      "playabilityStatus": {
        "status": "OK"
      },
      "streamingData": {
        "adaptiveFormats": [
          {
            "itag": 251,
            "signatureCipher": "s=encrypted&url=https%3A%2F%2Fexample.test%2Faudio.webm",
            "mimeType": "audio/webm; codecs=\"opus\"",
            "bitrate": 132000
          }
        ]
      }
    }
    """.trimIndent()

private val blockedFixture =
    """
    {
      "playabilityStatus": {
        "status": "ERROR",
        "reason": "This video is unavailable"
      }
    }
    """.trimIndent()
