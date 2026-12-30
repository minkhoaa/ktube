package com.ktuber.mediaengine.host

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class EngineDeepLinksTest {
    class Host : Activity() {
        lateinit var links: EngineDeepLinks<Any>
        lateinit var engine: Any
        val received = mutableListOf<String>()

        override fun onCreate(state: Bundle?) {
            super.onCreate(state)
            links.accept(engine, intent, state != null) { received.add(it) }
        }

        public override fun onNewIntent(intent: Intent) {
            super.onNewIntent(intent)
            links.accept(engine, intent) { received.add(it) }
        }
    }

    @Test
    fun retainedDownloadEngineDeliversViewAndSendOnceAcrossActivityDestruction() {
        val links = EngineDeepLinks<Any>()
        val retained = Any()
        fun host(engine: Any, intent: Intent, state: Bundle? = null) =
            Robolectric.buildActivity(Host::class.java, intent).apply {
                get().links = links
                get().engine = engine
                create(state)
            }
        fun view(id: String) = Intent(Intent.ACTION_VIEW, Uri.parse("https://youtu.be/$id"))
        fun send(id: String) = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, "https://youtu.be/$id")

        val cold = host(retained, view("cold"))
        assertEquals(emptyList<String>(), cold.get().received)
        assertEquals("https://youtu.be/cold", links.initial(retained))
        assertNull(links.initial(retained))
        cold.destroy()

        val restored = host(retained, view("cold"), Bundle())
        assertEquals(emptyList<String>(), restored.get().received)
        restored.destroy()

        for (link in listOf(::view, ::send)) {
            val warm = host(retained, link("first"))
            warm.get().onNewIntent(link("second"))
            assertEquals(listOf("https://youtu.be/first", "https://youtu.be/second"), warm.get().received)
            assertNull(links.initial(retained))
            warm.destroy()
        }

        val otherEngine = Any()
        val other = host(otherEngine, send("other"))
        assertEquals(emptyList<String>(), other.get().received)
        assertEquals("https://youtu.be/other", links.initial(otherEngine))
        other.destroy()
    }
}
