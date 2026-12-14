package com.tuneup.shared.youtube

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/** Edge cases for the WEB (www.youtube.com) search structure the app actually uses. */
class SearchParserEdgeCaseTest {
    private fun video(id: String, title: String, length: String? = "3:45", owner: String = "Artist"): String {
        val lengthJson = length?.let { """, "lengthText": { "simpleText": "$it" }""" } ?: ""
        return """
        {
          "videoRenderer": {
            "videoId": "$id",
            "title": { "runs": [ { "text": "$title" } ] },
            "ownerText": { "runs": [ { "text": "$owner" } ] },
            "thumbnail": { "thumbnails": [ { "url": "https://example.test/s.jpg" }, { "url": "https://example.test/l.jpg" } ] }
            $lengthJson
          }
        }
        """.trimIndent()
    }

    private fun webResponse(vararg videos: String): String = """
        {
          "contents": {
            "twoColumnSearchResultsRenderer": {
              "primaryContents": {
                "sectionListRenderer": {
                  "contents": [
                    { "itemSectionRenderer": { "contents": [ ${videos.joinToString(",")} ] } }
                  ]
                }
              }
            }
          }
        }
    """.trimIndent()

    @Test
    fun parsesWebVideoRenderer() {
        val result = SearchParser.parseSongs("q", webResponse(video("v1", "Song One", "4:05", "Band")))
        assertEquals(1, result.items.size)
        val item = result.items.single()
        assertEquals("v1", item.id)
        assertEquals("Song One", item.title)
        assertEquals("Band", item.artists)
        assertEquals("4:05", item.duration)
        assertEquals("https://example.test/l.jpg", item.thumbnailUrl)
    }

    @Test
    fun dropsDuplicateVideoIds() {
        val result = SearchParser.parseSongs("q", webResponse(video("v1", "A"), video("v1", "A again"), video("v2", "B")))
        assertEquals(listOf("v1", "v2"), result.items.map { it.id })
    }

    @Test
    fun liveVideoHasNoDuration() {
        val result = SearchParser.parseSongs("q", webResponse(video("v1", "Live radio", length = null), video("v2", "x", length = "LIVE")))
        assertNull(result.items[0].duration)
        assertNull(result.items[1].duration)
    }

    @Test
    fun emptyResponseGivesNoItems() {
        assertEquals(0, SearchParser.parseSongs("q", "{}").items.size)
        assertEquals(0, SearchParser.parseSongs("q", webResponse()).items.size)
    }

    @Test
    fun handlesEmojiAndQuotesInTitles() {
        val result = SearchParser.parseSongs("🔥", webResponse(video("v1", "Fire 🔥 \\\"Live\\\" & <Remix>")))
        assertEquals("Fire 🔥 \"Live\" & <Remix>", result.items.single().title)
    }

    /**
     * A song whose title contains the region-block phrase must not make the whole search fail.
     * (The region check scans every "text" field and the raw JSON, so titles trigger it.)
     */
    @Test
    fun titleMentioningRegionBlockIsNotTreatedAsRegionError() {
        val result = SearchParser.parseSongs(
            "not available in your country",
            webResponse(video("v1", "This video is not available in your country (song)")),
        )
        assertEquals(1, result.items.size)
    }

    @Test
    fun hourLongDurationKept() {
        val result = SearchParser.parseSongs("q", webResponse(video("v1", "Mix", "1:02:03")))
        assertEquals("1:02:03", result.items.single().duration)
    }
}
