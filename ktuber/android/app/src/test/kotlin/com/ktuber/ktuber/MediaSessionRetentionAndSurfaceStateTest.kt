package com.ktuber.ktuber

import androidx.media3.common.util.UnstableApi
import com.ktuber.mediaengine.player.KtuberMedia3Engine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@UnstableApi
class MediaSessionRetentionAndSurfaceStateTest {
    @Test
    fun foregroundRetentionPolicyRetainsAcrossAutoAdvanceAndRecoveryWithBoundedCap() {
        val policy = ForegroundRetentionPolicy(maxContinuousRetentionMs = 25_000L)

        assertEquals(
            0L,
            policy.evaluateRetentionDelayMs(1_000L, KtuberMedia3Engine.ForegroundRetentionPhase.AUTO_ADVANCE),
        )

        policy.onForegroundPromoted()
        assertEquals(
            10_000L,
            policy.evaluateRetentionDelayMs(1_000L, KtuberMedia3Engine.ForegroundRetentionPhase.AUTO_ADVANCE),
        )
        assertTrue(policy.isRetaining)

        assertEquals(
            6_000L,
            policy.evaluateRetentionDelayMs(5_000L, KtuberMedia3Engine.ForegroundRetentionPhase.AUTO_ADVANCE),
        )

        assertEquals(
            15_000L,
            policy.evaluateRetentionDelayMs(6_000L, KtuberMedia3Engine.ForegroundRetentionPhase.RECOVERY_OR_PREPARING),
        )

        assertEquals(
            0L,
            policy.evaluateRetentionDelayMs(21_000L, KtuberMedia3Engine.ForegroundRetentionPhase.RECOVERY_OR_PREPARING),
        )
        assertFalse(policy.isRetaining)
    }

    @Test
    fun foregroundRetentionPolicyDropsImmediatelyOnNonePhaseOrStartDenied() {
        val policy = ForegroundRetentionPolicy()
        policy.onForegroundPromoted()
        assertEquals(
            15_000L,
            policy.evaluateRetentionDelayMs(100L, KtuberMedia3Engine.ForegroundRetentionPhase.RECOVERY_OR_PREPARING),
        )

        assertEquals(
            0L,
            policy.evaluateRetentionDelayMs(200L, KtuberMedia3Engine.ForegroundRetentionPhase.NONE),
        )
        assertFalse(policy.isRetaining)

        policy.onForegroundPromoted()
        policy.onForegroundStartDenied()
        assertEquals(
            0L,
            policy.evaluateRetentionDelayMs(300L, KtuberMedia3Engine.ForegroundRetentionPhase.AUTO_ADVANCE),
        )
    }

    @Test
    fun foregroundRetentionPolicyEnforcesHardCapAcrossPhaseTransitions() {
        val policy = ForegroundRetentionPolicy(maxContinuousRetentionMs = 12_000L)
        policy.onForegroundPromoted()

        assertEquals(
            10_000L,
            policy.evaluateRetentionDelayMs(1_000L, KtuberMedia3Engine.ForegroundRetentionPhase.AUTO_ADVANCE),
        )
        assertEquals(
            4_000L,
            policy.evaluateRetentionDelayMs(9_000L, KtuberMedia3Engine.ForegroundRetentionPhase.RECOVERY_OR_PREPARING),
        )
        assertEquals(
            0L,
            policy.evaluateRetentionDelayMs(13_000L, KtuberMedia3Engine.ForegroundRetentionPhase.RECOVERY_OR_PREPARING),
        )
    }

    @Test
    fun slotSurfaceStateFencesCleanupSnapshotsAndRejectsInvalidSurfaces() {
        data class FakeSurface(val id: Int, var valid: Boolean = true)

        val state = SlotSurfaceState<FakeSurface> { it.valid }
        val first = FakeSurface(1, valid = true)
        assertEquals(first, state.resolveAttachableSurface { first })

        val snap = state.snapshot()
        assertEquals(first, snap.surface)
        assertEquals(1L, snap.epoch)

        val second = FakeSurface(2, valid = true)
        assertEquals(second, state.onSurfaceAvailable(second))
        assertFalse(state.onSurfaceCleanup(snap.epoch))
        assertEquals(second, state.currentSurface)

        val snap2 = state.snapshot()
        assertTrue(state.onSurfaceCleanup(snap2.epoch))
        assertTrue(state.isCleanedUp)
        assertNull(state.currentSurface)
        assertNull(state.resolveAttachableSurface { FakeSurface(3, valid = true) })

        val invalid = FakeSurface(4, valid = false)
        assertNull(state.onSurfaceAvailable(invalid))
        assertFalse(state.isCleanedUp)
        assertNull(state.currentSurface)

        val recovered = FakeSurface(5, valid = true)
        assertEquals(recovered, state.onSurfaceAvailable(recovered))
        assertEquals(recovered, state.release())
        assertNull(state.currentSurface)
    }
}
