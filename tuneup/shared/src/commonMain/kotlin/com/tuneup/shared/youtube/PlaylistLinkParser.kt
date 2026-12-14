package com.tuneup.shared.youtube

/**
 * Pulls a playlist id out of whatever the user pasted:
 * - `https://www.youtube.com/playlist?list=<id>` (also `m.`, `music.` and no scheme)
 * - `https://www.youtube.com/watch?v=<video>&list=<id>`
 * - `https://youtu.be/<video>?list=<id>`
 * - a bare list id (`PL…`, `OLAK5uy_…`, `RD…`, …)
 */
object PlaylistLinkParser {
    private val idPattern = Regex("^[A-Za-z0-9_-]+$")
    // Known list-id prefixes, with enough characters after them to not match ordinary words.
    private val bareListIdPattern = Regex("^(PL|OL|RD|UU|FL|PU)[A-Za-z0-9_-]{10,}$")
    private val youTubeHosts = setOf(
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "music.youtube.com",
        "youtu.be",
        "www.youtube-nocookie.com",
        "youtube-nocookie.com",
    )

    fun parse(input: String): PlaylistLink? {
        val text = input.trim()
        if (text.isEmpty()) return null

        // A bare id: no slashes, dots or query characters.
        if (text.none { it == '/' || it == '.' || it == '?' || it == '=' }) {
            return if (bareListIdPattern.matches(text)) {
                PlaylistLink(listId = text, videoId = null)
            } else {
                null
            }
        }

        val withoutScheme = text.substringAfter("://", text)
        val hostAndPath = withoutScheme.substringBefore('?').substringBefore('#')
        val host = hostAndPath.substringBefore('/').substringBefore(':').lowercase()
        if (host !in youTubeHosts) return null
        val path = hostAndPath.substringAfter('/', "")

        val query = withoutScheme.substringAfter('?', "").substringBefore('#')
        val params = query.split('&')
            .filter { it.isNotEmpty() }
            .associate { pair ->
                pair.substringBefore('=') to decode(pair.substringAfter('=', ""))
            }

        val listId = params["list"]?.trim()?.takeIf { it.isNotEmpty() && idPattern.matches(it) }
            ?: return null
        val videoId = when {
            host == "youtu.be" -> path.substringBefore('/')
            else -> params["v"]
        }?.trim()?.takeIf { it.isNotEmpty() && idPattern.matches(it) }

        return PlaylistLink(listId = listId, videoId = videoId)
    }

    /** True when `input` looks like something `parse` accepts (used to pre-fill from the clipboard). */
    fun isPlaylistLink(input: String): Boolean = parse(input) != null

    private fun decode(value: String): String {
        if ('%' !in value && '+' !in value) return value
        val bytes = ArrayList<Byte>(value.length)
        var index = 0
        while (index < value.length) {
            val char = value[index]
            when {
                char == '%' && index + 2 <= value.lastIndex -> {
                    val hex = value.substring(index + 1, index + 3).toIntOrNull(16)
                    if (hex != null) {
                        bytes += hex.toByte()
                        index += 3
                        continue
                    }
                    bytes += char.code.toByte()
                }
                char == '+' -> bytes += ' '.code.toByte()
                else -> char.toString().encodeToByteArray().forEach { bytes += it }
            }
            index++
        }
        return bytes.toByteArray().decodeToString()
    }
}
