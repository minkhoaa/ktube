package com.ktuber.mediaengine.host

import android.content.Intent
import java.util.WeakHashMap

class EngineDeepLinks<E : Any> {
    private class Inbox {
        var ready = false
        var lastLink: String? = null
    }

    private val inboxes = WeakHashMap<E, Inbox>()

    fun initial(engine: E): String? {
        val inbox = inboxes.getOrPut(engine) { Inbox() }
        if (inbox.ready) return null
        inbox.ready = true
        return inbox.lastLink
    }

    fun accept(engine: E, intent: Intent, restoring: Boolean = false, deliver: (String) -> Unit) {
        val link = when (intent.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> if (intent.type == "text/plain") {
                intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            } else null
            else -> null
        } ?: return
        val inbox = inboxes.getOrPut(engine) { Inbox() }
        if (restoring && inbox.lastLink == link) return
        inbox.lastLink = link
        if (inbox.ready) deliver(link)
    }
}
