package com.tuneup.shared.youtube

/** A YouTube playlist reference taken from a pasted link (or a bare list id). */
data class PlaylistLink(
    /** The `list=` id, e.g. `PL…`, `OLAK5uy_…`, `RD…`. */
    val listId: String,
    /** The `v=` video (or the `youtu.be/<id>` path), if the link had one. */
    val videoId: String?,
) {
    /**
     * Auto-generated "Mix" / radio playlists (`RD…`). `browse` can't open them ("This
     * playlist type is unviewable"), so they're read through `next`. `RDCLAK5uy_…` ids
     * are YouTube Music's curated playlists: those are regular, browsable playlists.
     */
    val isMix: Boolean
        get() = listId.startsWith("RD") && !listId.startsWith("RDCLAK")

    /**
     * Video to seed a Mix with: the link's `v=`, else the id embedded in the list id
     * (`RD<videoId>`, `RDAMVM<videoId>`, `RDMM<videoId>`, `RDEM<videoId>`).
     */
    val seedVideoId: String?
        get() {
            if (!isMix) return null
            videoId?.let { return it }
            val rest = listId.removePrefix("RD")
            if (rest.length == VIDEO_ID_LENGTH) return rest
            for (prefix in listOf("AMVM", "MM", "EM")) {
                if (rest.startsWith(prefix) && rest.length == prefix.length + VIDEO_ID_LENGTH) {
                    return rest.removePrefix(prefix)
                }
            }
            return null
        }

    private companion object {
        const val VIDEO_ID_LENGTH = 11
    }
}

/** A playlist fetched from YouTube. Items reuse `SearchItem` so the app can play them directly. */
data class YouTubePlaylist(
    val listId: String,
    val title: String,
    val author: String?,
    val isMix: Boolean,
    val items: List<SearchItem>,
)

class PlaylistFetchException(
    message: String,
) : Exception(message)
