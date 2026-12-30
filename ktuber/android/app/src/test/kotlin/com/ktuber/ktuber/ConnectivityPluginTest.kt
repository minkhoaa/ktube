package com.ktuber.ktuber

import org.junit.Assert.assertEquals
import org.junit.Test

class ConnectivityPluginTest {
    private var active = DefaultNetwork(1, internet = true, validated = true)
    private lateinit var changed: () -> Unit
    private val posts = mutableListOf<() -> Unit>()
    private val events = mutableListOf<Map<String, Any?>>()
    private var registrations = 0
    private var fail = false
    private val monitor = ConnectivityMonitor(
        observe = { active },
        register = { notify ->
            check(!fail)
            registrations++
            changed = notify
            return@ConnectivityMonitor { registrations-- }
        },
        post = { posts.add(it) },
        elapsed = { 123L },
    )

    private fun callback() {
        changed()
        posts.removeAt(0)()
    }

    @Test fun oldNetworkLostAfterReplacement() {
        monitor.listen { events.add(it) }
        active = active.copy(handle = 2)
        callback()
        callback()
        assertEquals(listOf(1L, 2L, 2L), events.map { it["networkHandle"] })
        assertEquals(listOf(true, true, true), events.map { it["validated"] })
        assertEquals(listOf(1L, 2L, 3L), events.map { it["revision"] })
    }

    @Test fun validationArrivesAfterAvailable() {
        monitor.listen { events.add(it) }
        active = active.copy(handle = 2, validated = false)
        callback()
        active = active.copy(validated = true)
        callback()
        assertEquals(listOf(true, false, true), events.map { it["validated"] })
    }

    @Test fun resumeReconcilesMissedCallbacks() {
        val replacement = active
        active = DefaultNetwork()
        monitor.listen { events.add(it) }
        active = replacement
        monitor.refresh()
        assertEquals(listOf(false, true), events.map { it["validated"] })
    }

    @Test fun cancelAndRelistenIgnoresOldPosts() {
        monitor.listen { events.add(it) }
        changed()
        monitor.cancel()
        assertEquals(0, registrations)
        monitor.listen { events.add(it) }
        posts.single()()
        assertEquals(2, events.size)
        assertEquals(1, registrations)
    }

    @Test fun registrationFailureCanRecover() {
        fail = true
        monitor.listen { events.add(it) }
        fail = false
        monitor.refresh()
        monitor.refresh()
        assertEquals(listOf(false, true, true), events.map { it["monitoringActive"] })
        assertEquals(1, registrations)
    }

    @Test fun sameNetworkValidationTransition() {
        monitor.listen { events.add(it) }
        active = active.copy(validated = false)
        callback()
        active = active.copy(validated = true)
        callback()
        assertEquals(listOf(true, false, true), events.map { it["validated"] })
        assertEquals(setOf(1L), events.map { it["networkHandle"] }.toSet())
    }
}
