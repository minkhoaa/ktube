package com.ktuber.ktuber

internal fun readYouTubeCookies(read: (String) -> String?): Map<String, String?> =
    listOf("https://www.youtube.com", "https://m.youtube.com").associateWith(read)
