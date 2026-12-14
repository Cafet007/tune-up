package com.tuneup.shared.youtube

import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.startCoroutine
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PlaylistLinkParserTest {
    @Test
    fun parsesMixShareLink() {
        val link = PlaylistLinkParser.parse(
            "https://youtube.com/playlist?list=RD5dPwBWvmcbQ&playnext=1&si=vHocizzTb8exBKmF",
        )!!
        assertEquals("RD5dPwBWvmcbQ", link.listId)
        assertNull(link.videoId)
        assertTrue(link.isMix)
        assertEquals("5dPwBWvmcbQ", link.seedVideoId)
    }

    @Test
    fun parsesAllLinkShapes() {
        val id = "PL7DA3D097D6FDBC02"
        val cases = mapOf(
            "https://www.youtube.com/playlist?list=$id" to null,
            "https://music.youtube.com/playlist?list=$id&si=abc" to null,
            "https://m.youtube.com/playlist?list=$id" to null,
            "youtube.com/playlist?list=$id" to null,
            "https://www.youtube.com/watch?v=XFkzRNyygfk&list=$id&index=3" to "XFkzRNyygfk",
            "https://youtu.be/XFkzRNyygfk?list=$id&t=10" to "XFkzRNyygfk",
            "  $id\n" to null,
        )
        for ((input, videoId) in cases) {
            val link = PlaylistLinkParser.parse(input)
            assertEquals(id, link?.listId, "list id from \"$input\"")
            assertEquals(videoId, link?.videoId, "video id from \"$input\"")
            assertFalse(link!!.isMix)
            assertNull(link.seedVideoId)
        }
    }

    @Test
    fun watchLinkSeedsMixWithItsVideo() {
        val link = PlaylistLinkParser.parse("https://www.youtube.com/watch?v=abcdefghijk&list=RDabcdefghijk&start_radio=1")!!
        assertTrue(link.isMix)
        assertEquals("abcdefghijk", link.seedVideoId)
    }

    @Test
    fun derivesSeedFromRadioIds() {
        assertEquals("5dPwBWvmcbQ", PlaylistLink("RDAMVM5dPwBWvmcbQ", null).seedVideoId)
        assertEquals("5dPwBWvmcbQ", PlaylistLink("RDMM5dPwBWvmcbQ", null).seedVideoId)
        assertNull(PlaylistLink("RDGMEMQ1dJ7wXfLlqCjwV0xfSNbA", null).seedVideoId)
    }

    @Test
    fun youTubeMusicCuratedListsAreNotMixes() {
        val link = PlaylistLinkParser.parse("https://music.youtube.com/playlist?list=RDCLAK5uy_kmPRjHDECIcuVwnKsx2Ng7fyNgFKWNJFs")!!
        assertFalse(link.isMix)
    }

    @Test
    fun albumListIdsAreAccepted() {
        val link = PlaylistLinkParser.parse("https://music.youtube.com/playlist?list=OLAK5uy_nMr9h2VlS-2PULbyFHJQkRsmYRP2fmKgg")!!
        assertEquals("OLAK5uy_nMr9h2VlS-2PULbyFHJQkRsmYRP2fmKgg", link.listId)
        assertFalse(link.isMix)
    }

    @Test
    fun rejectsNonPlaylistInput() {
        assertNull(PlaylistLinkParser.parse(""))
        assertNull(PlaylistLinkParser.parse("daft punk"))
        assertNull(PlaylistLinkParser.parse("https://www.youtube.com/watch?v=XFkzRNyygfk"))
        assertNull(PlaylistLinkParser.parse("https://example.com/playlist?list=PL7DA3D097D6FDBC02"))
        assertNull(PlaylistLinkParser.parse("XFkzRNyygfk"))
        assertNull(PlaylistLinkParser.parse("PLAYLIST"))
    }
}

class PlaylistParserTest {
    @Test
    fun parsesMixFromNextResponse() {
        val page = PlaylistParser.parseMix(mixNextFixture)
        assertEquals(
            "Mix - Justice - Flower In A Hurricane (ft Tame Impala, SZA, King Gizzard & the Lizard Wizard) [from GTAVI]",
            page.title,
        )
        assertEquals(listOf("5dPwBWvmcbQ", "tSg_rARSw9w", "XXYlFuWEuKI"), page.items.map { it.id })
        val first = page.items.first()
        assertEquals("Justice - Flower In A Hurricane (ft Tame Impala, SZA, King Gizzard & the Lizard Wizard) [from GTAVI]", first.title)
        assertEquals("Justice", first.artists)
        assertEquals("3:45", first.duration)
        assertTrue(first.thumbnailUrl!!.startsWith("https://i.ytimg.com/vi/5dPwBWvmcbQ/"))
        assertEquals("7clouds", page.items[1].artists)
        assertNull(page.continuation)
    }

    @Test
    fun parsesBrowseLockupItemsAndContinuation() {
        val page = PlaylistParser.parseBrowse(browseFixture)
        assertEquals("90's Hits - Greatest 1990's Music Hits (Best 90’s Songs Playlist)", page.title)
        assertEquals(2, page.items.size)
        val first = page.items.first()
        assertEquals("XFkzRNyygfk", first.id)
        assertEquals("Radiohead - Creep", first.title)
        assertEquals("Radiohead", first.artists)
        assertEquals("3:57", first.duration)
        assertTrue(first.thumbnailUrl!!.contains("/vi/XFkzRNyygfk/"))
        assertTrue(page.continuation!!.startsWith("4qmFsgJh"))
        assertEquals("CgtSV3huQjZPbElfRSjqw_7YBjIKCgJNThIEGgAgMQ%3D%3D", page.visitorData)
    }

    @Test
    fun parsesContinuationPage() {
        val page = PlaylistParser.parseContinuation(continuationFixture)
        assertEquals(2, page.items.size)
        assertTrue(page.items.all { it.id.isNotEmpty() && it.title.isNotEmpty() && it.duration != null })
        assertNull(page.continuation)
    }

    @Test
    fun parsesLegacyPlaylistVideoRenderer() {
        val page = PlaylistParser.parseBrowse(legacyBrowseFixture)
        assertEquals("Old Layout", page.title)
        assertEquals(listOf("abc123def45"), page.items.map { it.id })
        assertEquals("Some Artist", page.items.first().artists)
        assertEquals("4:01", page.items.first().duration)
        assertEquals("TOKEN2", page.continuation)
    }

    @Test
    fun surfacesAlertForUnviewablePlaylist() {
        val error = assertFailsWith<PlaylistFetchException> {
            PlaylistParser.parseBrowse(unviewableFixture)
        }
        assertEquals("This playlist type is unviewable.", error.message)
    }
}

class YouTubePlaylistClientTest {
    @Test
    fun mixUsesNextWithSeedVideo() {
        val transport = FakeTransport { endpoint, _ ->
            assertEquals("next", endpoint)
            mixNextFixture
        }
        val link = PlaylistLinkParser.parse("https://youtube.com/playlist?list=RD5dPwBWvmcbQ&playnext=1&si=vHocizzTb8exBKmF")!!
        val playlist = runSync { YouTubePlaylistClient(transport).fetch(link) }
        assertTrue(playlist.isMix)
        assertEquals("RD5dPwBWvmcbQ", playlist.listId)
        assertEquals(3, playlist.items.size)
        assertTrue(transport.bodies.single().contains("\"playlistId\":\"RD5dPwBWvmcbQ\""))
        assertTrue(transport.bodies.single().contains("\"videoId\":\"5dPwBWvmcbQ\""))
    }

    @Test
    fun regularPlaylistFollowsContinuations() {
        val transport = FakeTransport { endpoint, body ->
            assertEquals("browse", endpoint)
            if (body.contains("\"browseId\":\"VLPL7DA3D097D6FDBC02\"")) browseFixture else continuationFixture
        }
        val playlist = runSync {
            YouTubePlaylistClient(transport).fetch(PlaylistLink("PL7DA3D097D6FDBC02", null))
        }
        assertFalse(playlist.isMix)
        assertEquals(4, playlist.items.size)
        assertEquals(2, transport.bodies.size)
        assertTrue(transport.bodies[1].contains("\"continuation\":\"4qmFsgJh"))
        // The continuation reuses the first response's visitor data.
        assertEquals("CgtSV3huQjZPbElfRSjqw_7YBjIKCgJNThIEGgAgMQ%3D%3D", transport.visitorData[1])
    }

    @Test
    fun stopsAtPageLimit() {
        val transport = FakeTransport { _, body ->
            if (body.contains("browseId")) browseFixture else continuationLoopFixture
        }
        val playlist = runSync {
            YouTubePlaylistClient(transport, maxPages = 3).fetch(PlaylistLink("PL7DA3D097D6FDBC02", null))
        }
        assertEquals(3, transport.bodies.size)
        assertEquals(3, playlist.items.size)
    }
}

private class FakeTransport(
    private val respond: (endpoint: String, body: String) -> String,
) : InnertubeTransport {
    val bodies = mutableListOf<String>()
    val visitorData = mutableListOf<String?>()

    override suspend fun post(endpoint: String, jsonBody: String, visitorData: String?): String {
        bodies += jsonBody
        this.visitorData += visitorData
        return respond(endpoint, jsonBody)
    }
}

/** Runs a suspend block that never actually suspends (the fake transport returns at once). */
private fun <T> runSync(block: suspend () -> T): T {
    var outcome: Result<T>? = null
    block.startCoroutine(Continuation(EmptyCoroutineContext) { outcome = it })
    return outcome!!.getOrThrow()
}

// Trimmed real responses (WEB client, 2026-12-14). Only the fields the parser reads are kept.

/** `next` with playlistId=RD5dPwBWvmcbQ, videoId=5dPwBWvmcbQ (first 3 of 25 items). */
private val mixNextFixture =
    """
    {
     "responseContext": {
      "visitorData": "CgtPWURHeV9NaXRwcyjKw_7YBjIKCgJNThIEGgAgTA%3D%3D"
     },
     "contents": {
      "twoColumnWatchNextResults": {
       "playlist": {
        "playlist": {
         "title": "Mix - Justice - Flower In A Hurricane (ft Tame Impala, SZA, King Gizzard & the Lizard Wizard) [from GTAVI]",
         "contents": [
          {
           "playlistPanelVideoRenderer": {
            "title": {
             "simpleText": "Justice - Flower In A Hurricane (ft Tame Impala, SZA, King Gizzard & the Lizard Wizard) [from GTAVI]"
            },
            "longBylineText": {
             "runs": [
              {
               "text": "Justice"
              }
             ]
            },
            "thumbnail": {
             "thumbnails": [
              {
               "url": "https://i.ytimg.com/vi/5dPwBWvmcbQ/hqdefault.jpg?sqp=-oaymwEcCPYBEIoBSFXyq4qpAw4IARUAAIhCGAFwAcABBg==&rs=AOn4CLC28AWX6NXFxSWSVsHH0ZAL7p9irw",
               "width": 246,
               "height": 138
              },
              {
               "url": "https://i.ytimg.com/vi/5dPwBWvmcbQ/hqdefault.jpg?sqp=-oaymwEcCNACELwBSFXyq4qpAw4IARUAAIhCGAFwAcABBg==&rs=AOn4CLAq5lYrEgVWT2loeNoIbj85Nv52ug",
               "width": 336,
               "height": 188
              }
             ]
            },
            "lengthText": {
             "simpleText": "3:45"
            },
            "videoId": "5dPwBWvmcbQ",
            "shortBylineText": {
             "runs": [
              {
               "text": "Justice"
              }
             ]
            },
            "navigationEndpoint": {
             "watchEndpoint": {
              "videoId": "5dPwBWvmcbQ",
              "playlistId": "RD5dPwBWvmcbQ",
              "index": 0
             }
            }
           }
          },
          {
           "playlistPanelVideoRenderer": {
            "title": {
             "simpleText": "Justice - Flower In A Hurricane (Lyrics) ft. Tame Impala, SZA, King Gizzard & the Lizard Wizard"
            },
            "longBylineText": {
             "runs": [
              {
               "text": "7clouds"
              }
             ]
            },
            "thumbnail": {
             "thumbnails": [
              {
               "url": "https://i.ytimg.com/vi/tSg_rARSw9w/hqdefault.jpg?sqp=-oaymwEcCPYBEIoBSFXyq4qpAw4IARUAAIhCGAFwAcABBg==&rs=AOn4CLDJWeoV-iDFtwcUEWaJxsihSKbBPQ",
               "width": 246,
               "height": 138
              },
              {
               "url": "https://i.ytimg.com/vi/tSg_rARSw9w/hqdefault.jpg?sqp=-oaymwEcCNACELwBSFXyq4qpAw4IARUAAIhCGAFwAcABBg==&rs=AOn4CLAGBToHySk-phhD4gisUt0HxHDxeQ",
               "width": 336,
               "height": 188
              }
             ]
            },
            "lengthText": {
             "simpleText": "3:42"
            },
            "videoId": "tSg_rARSw9w",
            "shortBylineText": {
             "runs": [
              {
               "text": "7clouds"
              }
             ]
            },
            "navigationEndpoint": {
             "watchEndpoint": {
              "videoId": "tSg_rARSw9w",
              "playlistId": "RD5dPwBWvmcbQ",
              "index": 1
             }
            }
           }
          },
          {
           "playlistPanelVideoRenderer": {
            "title": {
             "simpleText": "The Weeknd - Save Your Tears (Official Music Video)"
            },
            "longBylineText": {
             "runs": [
              {
               "text": "The Weeknd"
              }
             ]
            },
            "thumbnail": {
             "thumbnails": [
              {
               "url": "https://i.ytimg.com/vi/XXYlFuWEuKI/hqdefault.jpg?sqp=-oaymwEcCPYBEIoBSFXyq4qpAw4IARUAAIhCGAFwAcABBg==&rs=AOn4CLBWdZRYPOWuTctZ8rRId52NTG8itQ",
               "width": 246,
               "height": 138
              },
              {
               "url": "https://i.ytimg.com/vi/XXYlFuWEuKI/hqdefault.jpg?sqp=-oaymwEcCNACELwBSFXyq4qpAw4IARUAAIhCGAFwAcABBg==&rs=AOn4CLBXuLqR_SoG_elN-AMAPIHNzGdvEw",
               "width": 336,
               "height": 188
              }
             ]
            },
            "lengthText": {
             "simpleText": "4:09"
            },
            "videoId": "XXYlFuWEuKI",
            "shortBylineText": {
             "runs": [
              {
               "text": "The Weeknd"
              }
             ]
            },
            "navigationEndpoint": {
             "watchEndpoint": {
              "videoId": "XXYlFuWEuKI",
              "playlistId": "RD5dPwBWvmcbQ",
              "index": 2
             }
            }
           }
          }
         ],
         "playlistId": "RD5dPwBWvmcbQ",
         "isInfinite": true,
         "longBylineText": {
          "simpleText": "Mixes are playlists YouTube makes for you"
         }
        }
       }
      }
     }
    }
    """.trimIndent()

/** `browse` with browseId=VLPL7DA3D097D6FDBC02 (first 2 of 100 items + continuation). */
private val browseFixture =
    """
    {
     "responseContext": {
      "visitorData": "CgtSV3huQjZPbElfRSjqw_7YBjIKCgJNThIEGgAgMQ%3D%3D"
     },
     "contents": {
      "twoColumnBrowseResultsRenderer": {
       "tabs": [
        {
         "tabRenderer": {
          "content": {
           "sectionListRenderer": {
            "contents": [
             {
              "itemSectionRenderer": {
               "contents": [
                {
                 "lockupViewModel": {
                  "contentImage": {
                   "thumbnailViewModel": {
                    "image": {
                     "sources": [
                      {
                       "url": "https://i.ytimg.com/vi/XFkzRNyygfk/hqdefault.jpg?sqp=-oaymwEgCPYBEIoBSFXyq4qpAxIIARUAAIhCGAFwAcABBrgC9xg=&rs=AOn4CLCuilnWKOSuzTU4hfEcPNFpPKWyRg",
                       "width": 246,
                       "height": 138
                      },
                      {
                       "url": "https://i.ytimg.com/vi/XFkzRNyygfk/hqdefault.jpg?sqp=-oaymwEgCNACELwBSFXyq4qpAxIIARUAAIhCGAFwAcABBrgC9xg=&rs=AOn4CLDKWRx4CvCWtKH0W6on0Gz1nDaYCw",
                       "width": 336,
                       "height": 188
                      }
                     ]
                    },
                    "overlays": [
                     {
                      "thumbnailBottomOverlayViewModel": {
                       "badges": [
                        {
                         "thumbnailBadgeViewModel": {
                          "text": "3:57",
                          "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"
                         }
                        }
                       ]
                      }
                     }
                    ]
                   }
                  },
                  "metadata": {
                   "lockupMetadataViewModel": {
                    "title": {
                     "content": "Radiohead - Creep"
                    },
                    "metadata": {
                     "contentMetadataViewModel": {
                      "metadataRows": [
                       {
                        "metadataParts": [
                         {
                          "text": {
                           "content": "Radiohead"
                          }
                         }
                        ]
                       },
                       {
                        "metadataParts": [
                         {
                          "text": {
                           "content": "1.6B views"
                          }
                         },
                         {
                          "text": {
                           "content": "18 years ago"
                          }
                         }
                        ]
                       }
                      ],
                      "delimiter": " • "
                     }
                    }
                   }
                  },
                  "contentId": "XFkzRNyygfk",
                  "contentType": "LOCKUP_CONTENT_TYPE_VIDEO"
                 }
                },
                {
                 "lockupViewModel": {
                  "contentImage": {
                   "thumbnailViewModel": {
                    "image": {
                     "sources": [
                      {
                       "url": "https://i.ytimg.com/vi/6NXnxTNIWkc/hqdefault.jpg?sqp=-oaymwEgCPYBEIoBSFXyq4qpAxIIARUAAIhCGAFwAcABBrgC9xg=&rs=AOn4CLCBOPbKvX1SfUbYDDxlaiqKdmULIw",
                       "width": 246,
                       "height": 138
                      },
                      {
                       "url": "https://i.ytimg.com/vi/6NXnxTNIWkc/hqdefault.jpg?sqp=-oaymwEgCNACELwBSFXyq4qpAxIIARUAAIhCGAFwAcABBrgC9xg=&rs=AOn4CLDvoPXlDryW1ChOYAU69R8iXQ6Y7A",
                       "width": 336,
                       "height": 188
                      }
                     ]
                    },
                    "overlays": [
                     {
                      "thumbnailBottomOverlayViewModel": {
                       "badges": [
                        {
                         "thumbnailBadgeViewModel": {
                          "text": "4:53",
                          "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"
                         }
                        }
                       ]
                      }
                     }
                    ]
                   }
                  },
                  "metadata": {
                   "lockupMetadataViewModel": {
                    "title": {
                     "content": "4 Non Blondes - What's Up (Official Music Video)"
                    },
                    "metadata": {
                     "contentMetadataViewModel": {
                      "metadataRows": [
                       {
                        "metadataParts": [
                         {
                          "text": {
                           "content": "4 Non Blondes"
                          }
                         }
                        ]
                       },
                       {
                        "metadataParts": [
                         {
                          "text": {
                           "content": "2.3B views"
                          }
                         },
                         {
                          "text": {
                           "content": "15 years ago"
                          }
                         }
                        ]
                       }
                      ],
                      "delimiter": " • "
                     }
                    }
                   }
                  },
                  "contentId": "6NXnxTNIWkc",
                  "contentType": "LOCKUP_CONTENT_TYPE_VIDEO"
                 }
                },
                {
                 "continuationItemViewModel": {
                  "trigger": "CONTINUATION_TRIGGER_ON_ITEM_SHOWN",
                  "continuationCommand": {
                   "innertubeCommand": {
                    "continuationCommand": {
                     "token": "4qmFsgJhEhRWTFBMN0RBM0QwOTdENkZEQkMwMho0Q0FGNkhsQlVPa05IWTJsRlJVMTVUa1ZTUTFFd1VYbFJha3BIVG5wS1FrOVZUUSUzRCUzRJoCElBMN0RBM0QwOTdENkZEQkMwMg%3D%3D",
                     "request": "CONTINUATION_REQUEST_TYPE_BROWSE"
                    }
                   }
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
        }
       ]
      }
     },
     "header": {
      "pageHeaderRenderer": {
       "pageTitle": "90's Hits - Greatest 1990's Music Hits (Best 90’s Songs Playlist)"
      }
     },
     "metadata": {
      "playlistMetadataRenderer": {
       "title": "90's Hits - Greatest 1990's Music Hits (Best 90’s Songs Playlist)"
      }
     }
    }
    """.trimIndent()

/** `browse` with the continuation token above (last 2 items of the final page). */
private val continuationFixture =
    """
    {
     "onResponseReceivedActions": [
      {
       "appendContinuationItemsAction": {
        "continuationItems": [
         {
          "lockupViewModel": {
           "contentImage": {
            "thumbnailViewModel": {
             "image": {
              "sources": [
               {
                "url": "https://i.ytimg.com/vi/SZEokpduGc4/hqdefault.jpg?sqp=-oaymwE9CPYBEIoBSFryq4qpAy8IARUAAAAAGAElAADIQj0AgKJDeAHwAQH4Ab4HgALQBYoCDAgAEAEYciBHKEEwDw==&rs=AOn4CLB6jo8lR7RD20Ze1U2qTFSlWwQ4cg",
                "width": 246,
                "height": 138
               },
               {
                "url": "https://i.ytimg.com/vi/SZEokpduGc4/hqdefault.jpg?sqp=-oaymwE9CNACELwBSFryq4qpAy8IARUAAAAAGAElAADIQj0AgKJDeAHwAQH4Ab4HgALQBYoCDAgAEAEYciBHKEEwDw==&rs=AOn4CLDcNv0paZsUHd0rbsJXodQPoBtcIA",
                "width": 336,
                "height": 188
               }
              ]
             },
             "overlays": [
              {
               "thumbnailBottomOverlayViewModel": {
                "badges": [
                 {
                  "thumbnailBadgeViewModel": {
                   "text": "2:39",
                   "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"
                  }
                 }
                ]
               }
              }
             ]
            }
           },
           "metadata": {
            "lockupMetadataViewModel": {
             "title": {
              "content": "Desmond Cheese - Venusian Funk (Official Video)"
             },
             "metadata": {
              "contentMetadataViewModel": {
               "metadataRows": [
                {
                 "metadataParts": [
                  {
                   "text": {
                    "content": "Desmond Cheese"
                   }
                  }
                 ]
                },
                {
                 "metadataParts": [
                  {
                   "text": {
                    "content": "22K views"
                   }
                  },
                  {
                   "text": {
                    "content": "1 month ago"
                   }
                  }
                 ]
                }
               ],
               "delimiter": " • "
              }
             }
            }
           },
           "contentId": "SZEokpduGc4",
           "contentType": "LOCKUP_CONTENT_TYPE_VIDEO"
          }
         },
         {
          "lockupViewModel": {
           "contentImage": {
            "thumbnailViewModel": {
             "image": {
              "sources": [
               {
                "url": "https://i.ytimg.com/vi/iqIq4B1rgl4/hqdefault.jpg?sqp=-oaymwEjCPYBEIoBSFryq4qpAxUIARUAAAAAGAElAADIQj0AgKJDeAE=&rs=AOn4CLAFOMl_sJMq45Gxdtu1Rbpg60sLKQ",
                "width": 246,
                "height": 138
               },
               {
                "url": "https://i.ytimg.com/vi/iqIq4B1rgl4/hqdefault.jpg?sqp=-oaymwEjCNACELwBSFryq4qpAxUIARUAAAAAGAElAADIQj0AgKJDeAE=&rs=AOn4CLCkozZKmd3lzQQ2wXhqJcFDGKlM5w",
                "width": 336,
                "height": 188
               }
              ]
             },
             "overlays": [
              {
               "thumbnailBottomOverlayViewModel": {
                "badges": [
                 {
                  "thumbnailBadgeViewModel": {
                   "text": "3:39",
                   "badgeStyle": "THUMBNAIL_OVERLAY_BADGE_STYLE_DEFAULT"
                  }
                 }
                ]
               }
              }
             ]
            }
           },
           "metadata": {
            "lockupMetadataViewModel": {
             "title": {
              "content": "Peter Andre - Mysterious Girl (Official Music Video)"
             },
             "metadata": {
              "contentMetadataViewModel": {
               "metadataRows": [
                {
                 "metadataParts": [
                  {
                   "text": {
                    "content": "RHINO"
                   }
                  }
                 ]
                },
                {
                 "metadataParts": [
                  {
                   "text": {
                    "content": "133M views"
                   }
                  },
                  {
                   "text": {
                    "content": "11 years ago"
                   }
                  }
                 ]
                }
               ],
               "delimiter": " • "
              }
             }
            }
           },
           "contentId": "iqIq4B1rgl4",
           "contentType": "LOCKUP_CONTENT_TYPE_VIDEO"
          }
         }
        ]
       }
      }
     ]
    }
    """.trimIndent()

/** A continuation page that keeps pointing at another page. */
private val continuationLoopFixture =
    """
    {
      "onResponseReceivedActions": [
        {
          "appendContinuationItemsAction": {
            "continuationItems": [
              {
                "lockupViewModel": {
                  "contentId": "loop0000001",
                  "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
                  "metadata": { "lockupMetadataViewModel": { "title": { "content": "Looping" } } }
                }
              },
              {
                "continuationItemViewModel": {
                  "continuationCommand": {
                    "innertubeCommand": { "continuationCommand": { "token": "NEXT" } }
                  }
                }
              }
            ]
          }
        }
      ]
    }
    """.trimIndent()

/** Pre-2026 layout: playlistVideoListRenderer → playlistVideoRenderer. */
private val legacyBrowseFixture =
    """
    {
      "contents": {
        "twoColumnBrowseResultsRenderer": {
          "tabs": [{
            "tabRenderer": {
              "content": {
                "sectionListRenderer": {
                  "contents": [{
                    "itemSectionRenderer": {
                      "contents": [{
                        "playlistVideoListRenderer": {
                          "contents": [
                            {
                              "playlistVideoRenderer": {
                                "videoId": "abc123def45",
                                "title": { "runs": [{ "text": "A Song" }] },
                                "shortBylineText": { "runs": [{ "text": "Some Artist" }] },
                                "lengthText": { "simpleText": "4:01" },
                                "thumbnail": { "thumbnails": [{ "url": "https://example.test/a.jpg" }] },
                                "isPlayable": true
                              }
                            },
                            {
                              "playlistVideoRenderer": {
                                "videoId": "deleted0000",
                                "title": { "runs": [{ "text": "[Deleted video]" }] },
                                "isPlayable": false
                              }
                            },
                            {
                              "continuationItemRenderer": {
                                "continuationEndpoint": { "continuationCommand": { "token": "TOKEN2" } }
                              }
                            }
                          ]
                        }
                      }]
                    }
                  }]
                }
              }
            }
          }]
        }
      },
      "header": { "playlistHeaderRenderer": { "title": { "simpleText": "Old Layout" } } }
    }
    """.trimIndent()

/** `browse` with browseId=VLRD5dPwBWvmcbQ (Mixes can't be browsed). */
private val unviewableFixture =
    """
    {
      "responseContext": {},
      "alerts": [{ "alertRenderer": { "type": "ERROR", "text": { "runs": [{ "text": "This playlist type is unviewable." }] } } }],
      "trackingParams": "CAAQhGciEwj"
    }
    """.trimIndent()
