package com.metrolist.shared.youtube

data class SearchResult(
    val query: String,
    val items: List<SearchItem>,
)

data class SearchItem(
    val id: String,
    val title: String,
    val artists: String,
    val album: String?,
    val duration: String?,
    val thumbnailUrl: String?,
    val explicit: Boolean,
) {
    val subtitle: String =
        listOfNotNull(
            artists.takeIf { it.isNotBlank() },
            album?.takeIf { it.isNotBlank() },
            duration?.takeIf { it.isNotBlank() },
        ).joinToString(" • ")
}
