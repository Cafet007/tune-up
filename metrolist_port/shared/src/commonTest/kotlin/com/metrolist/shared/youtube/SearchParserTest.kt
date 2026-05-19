package com.metrolist.shared.youtube

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertFailsWith

class SearchParserTest {
    @Test
    fun parsesSongShelfItems() {
        val result = SearchParser.parseSongs(
            query = "daft punk",
            jsonText = searchResponseFixture,
        )

        assertEquals("daft punk", result.query)
        assertEquals(1, result.items.size)

        val item = result.items.first()
        assertEquals("abc123", item.id)
        assertEquals("One More Time", item.title)
        assertEquals("Daft Punk", item.artists)
        assertEquals("Discovery", item.album)
        assertEquals("5:20", item.duration)
        assertEquals("https://example.test/large.jpg", item.thumbnailUrl)
        assertEquals("Daft Punk • Discovery • 5:20", item.subtitle)
        assertFalse(item.explicit)
    }

    @Test
    fun detectsRegionUnavailableMessage() {
        val error = assertFailsWith<SearchUnavailableException> {
            SearchParser.parseSongs(
                query = "daft punk",
                jsonText = regionUnavailableFixture,
            )
        }

        assertEquals(
            "YouTube Music is not available in this region. Turn on VPN and try again.",
            error.message,
        )
    }
}

private val searchResponseFixture =
    """
    {
      "contents": {
        "tabbedSearchResultsRenderer": {
          "tabs": [
            {
              "tabRenderer": {
                "content": {
                  "sectionListRenderer": {
                    "contents": [
                      {
                        "musicShelfRenderer": {
                          "contents": [
                            {
                              "musicResponsiveListItemRenderer": {
                                "playlistItemData": {
                                  "videoId": "abc123"
                                },
                                "thumbnail": {
                                  "musicThumbnailRenderer": {
                                    "thumbnail": {
                                      "thumbnails": [
                                        { "url": "https://example.test/small.jpg" },
                                        { "url": "https://example.test/large.jpg" }
                                      ]
                                    }
                                  }
                                },
                                "flexColumns": [
                                  {
                                    "musicResponsiveListItemFlexColumnRenderer": {
                                      "text": {
                                        "runs": [
                                          { "text": "One More Time" }
                                        ]
                                      }
                                    }
                                  },
                                  {
                                    "musicResponsiveListItemFlexColumnRenderer": {
                                      "text": {
                                        "runs": [
                                          { "text": "Daft Punk" },
                                          { "text": " • " },
                                          { "text": "Discovery" },
                                          { "text": " • " },
                                          { "text": "5:20" }
                                        ]
                                      }
                                    }
                                  }
                                ]
                              }
                            }
                          ]
                        }
                      }
                    ]
                  }
                }
              }
            }
          ]
        }
      }
    }
    """.trimIndent()

private val regionUnavailableFixture =
    """
    {
      "contents": {
        "sectionListRenderer": {
          "contents": [
            {
              "itemSectionRenderer": {
                "contents": [
                  {
                    "messageRenderer": {
                      "text": {
                        "runs": [
                          { "text": "YouTube Music is not available in your area" }
                        ]
                      }
                    }
                  }
                ]
              }
            }
          ]
        }
      }
    }
    """.trimIndent()
