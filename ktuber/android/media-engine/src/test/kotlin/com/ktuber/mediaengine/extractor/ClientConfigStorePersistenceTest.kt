package com.ktuber.mediaengine.extractor

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class ClientConfigStorePersistenceTest {
    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit().clear().commit()
    }

    @After
    fun tearDown() {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit().clear().commit()
    }

    @Test
    fun persistsAndRestoresVersionUserAgentSabrAndRoleOrderAcrossInstances() {
        val writer = ClientConfigStore(context)
        val applied = writer.applyRemoteConfigJson(
            """
            {
              "sabrEnabled": true,
              "roleOrder": {
                "WATCH": ["MWEB", "VISIONOS", "IOS_PRODUCER"],
                "LIVE": ["IOS", "ANDROID"]
              },
              "VISIONOS": {"clientVersion": "1.09", "supportsSabr": false},
              "IOS_PRODUCER": {"clientVersion": "0.150.1", "userAgent": "com.google.ios.youtubeproducer/0.150.1 (Custom)"},
              "ANDROID": {"clientVersion": "20.20.1"}
            }
            """.trimIndent(),
        )
        assertTrue(applied)

        val reader = ClientConfigStore(context)
        assertTrue(reader.sabrEnabled)
        assertEquals("1.09", reader.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion)
        assertFalse(reader.getProfile(ClientConfigStore.CLIENT_VISIONOS).supportsSabr)
        assertEquals("0.150.1", reader.getProfile(ClientConfigStore.CLIENT_IOS_PRODUCER).clientVersion)
        assertEquals(
            "com.google.ios.youtubeproducer/0.150.1 (Custom)",
            reader.getProfile(ClientConfigStore.CLIENT_IOS_PRODUCER).userAgent,
        )
        assertEquals("20.20.1", reader.getProfile(ClientConfigStore.CLIENT_ANDROID).clientVersion)
        assertTrue(reader.getProfile(ClientConfigStore.CLIENT_ANDROID).userAgent.contains("20.20.1"))
        assertEquals(
            listOf("MWEB", "VISIONOS", "IOS_PRODUCER"),
            reader.getProfilesForRole(PlaybackRole.WATCH).map { it.clientName },
        )
        assertEquals(
            listOf("IOS", "ANDROID"),
            reader.getProfilesForRole(PlaybackRole.LIVE).map { it.clientName },
        )
    }

    @Test
    fun clearingRoleOrderRemovesPersistedPreferenceKey() {
        val store = ClientConfigStore(context)
        store.overrideRoleOrder(PlaybackRole.SHORTS, listOf("ANDROID", "IOS"))
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        assertTrue(prefs.contains("role_order_SHORTS"))

        store.overrideRoleOrder(PlaybackRole.SHORTS, emptyList())
        assertFalse(prefs.contains("role_order_SHORTS"))

        val reloaded = ClientConfigStore(context)
        assertEquals(
            listOf("VISIONOS", "IOS_PRODUCER", "ANDROID", "IOS", "ANDROID_VR"),
            reloaded.getProfilesForRole(PlaybackRole.SHORTS).map { it.clientName },
        )
    }

    @Test
    fun rejectsEmptyOversizedMalformedAndInvalidClientFields() {
        val store = ClientConfigStore(context)
        assertFalse(store.applyRemoteConfigJson(""))
        assertFalse(store.applyRemoteConfigJson("   "))
        assertFalse(store.applyRemoteConfigJson("{" + "a".repeat(65_537) + "}"))
        assertFalse(store.applyRemoteConfigJson("not-json"))

        val longVersion = "1".repeat(65)
        val longUa = "U".repeat(513)
        assertFalse(
            store.applyRemoteConfigJson(
                """
                {
                  "ANDROID": {"clientVersion": "20.10 38"},
                  "IOS": {"clientVersion": "$longVersion"},
                  "VISIONOS": {"clientVersion": "1.09\n9"},
                  "IOS_PRODUCER": {"clientVersion": "0.150.0", "userAgent": "$longUa"},
                  "ANDROID_VR": {"clientVersion": "1.70.0", "userAgent": "bad\nua"}
                }
                """.trimIndent(),
            ),
        )
        assertEquals(
            ClientConfigStore.DEFAULT_ANDROID.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_ANDROID).clientVersion,
        )
        assertEquals(
            ClientConfigStore.DEFAULT_IOS.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_IOS).clientVersion,
        )
        assertEquals(
            ClientConfigStore.DEFAULT_VISIONOS.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion,
        )
        assertEquals(
            ClientConfigStore.DEFAULT_IOS_PRODUCER.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_IOS_PRODUCER).clientVersion,
        )
        assertEquals(
            ClientConfigStore.DEFAULT_ANDROID_VR.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_ANDROID_VR).clientVersion,
        )
    }

    @Test
    fun resetRemoteOverridesRestoresDefaultsClearsPrefsAndPreservesCountry() {
        var profileChangedCalls = 0
        val store = ClientConfigStore(context) { profileChangedCalls++ }
        assertTrue(store.setContentCountry("JP"))
        assertTrue(
            store.applyRemoteConfigJson(
                """
                {
                  "sabrEnabled": true,
                  "roleOrder": {"WATCH": ["ANDROID", "IOS"]},
                  "VISIONOS": {"clientVersion": "1.20", "supportsSabr": false},
                  "IOS_PRODUCER": {"clientVersion": "0.200.1", "userAgent": "custom-ua"}
                }
                """.trimIndent(),
            ),
        )

        val beforeRevision = store.profileRevision
        val beforeCalls = profileChangedCalls
        assertTrue(store.resetRemoteOverrides())
        assertTrue(store.profileRevision > beforeRevision)
        assertTrue(profileChangedCalls > beforeCalls)

        assertFalse(store.sabrEnabled)
        assertEquals(
            ClientConfigStore.DEFAULT_VISIONOS.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion,
        )
        assertTrue(store.getProfile(ClientConfigStore.CLIENT_VISIONOS).supportsSabr)
        assertEquals(
            ClientConfigStore.DEFAULT_IOS_PRODUCER.userAgent,
            store.getProfile(ClientConfigStore.CLIENT_IOS_PRODUCER).userAgent,
        )
        assertEquals("JP", store.getProfile(ClientConfigStore.CLIENT_VISIONOS).gl)
        assertEquals("JP", store.getProfile(ClientConfigStore.CLIENT_ANDROID).gl)
        assertEquals(
            listOf("VISIONOS", "IOS_PRODUCER", "ANDROID", "IOS", "ANDROID_VR"),
            store.getProfilesForRole(PlaybackRole.WATCH).map { it.clientName },
        )

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        assertTrue(prefs.all.isEmpty())

        val reloaded = ClientConfigStore(context)
        assertFalse(reloaded.sabrEnabled)
        assertEquals(
            ClientConfigStore.DEFAULT_VISIONOS.clientVersion,
            reloaded.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion,
        )
        assertFalse(store.resetRemoteOverrides())
    }

    @Test
    fun replaceModeClearsRemovedKeysWhileMalformedJsonPreservesExisting() {
        val store = ClientConfigStore(context)
        assertTrue(
            store.applyRemoteConfigJson(
                """
                {
                  "sabrEnabled": true,
                  "roleOrder": {"WATCH": ["ANDROID", "IOS"]},
                  "VISIONOS": {"clientVersion": "1.20", "supportsSabr": false},
                  "ANDROID": {"clientVersion": "20.20.0"}
                }
                """.trimIndent(),
                replace = true,
            ),
        )
        assertFalse(store.applyRemoteConfigJson("not-json", replace = true))
        assertTrue(store.sabrEnabled)
        assertEquals("1.20", store.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion)

        assertTrue(
            store.applyRemoteConfigJson(
                """{"ANDROID": {"clientVersion": "20.25.0"}}""",
                replace = true,
            ),
        )
        assertFalse(store.sabrEnabled)
        assertEquals(
            ClientConfigStore.DEFAULT_VISIONOS.clientVersion,
            store.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion,
        )
        assertTrue(store.getProfile(ClientConfigStore.CLIENT_VISIONOS).supportsSabr)
        assertEquals("20.25.0", store.getProfile(ClientConfigStore.CLIENT_ANDROID).clientVersion)
        assertEquals(
            listOf("VISIONOS", "IOS_PRODUCER", "ANDROID", "IOS", "ANDROID_VR"),
            store.getProfilesForRole(PlaybackRole.WATCH).map { it.clientName },
        )

        val reloaded = ClientConfigStore(context)
        assertFalse(reloaded.sabrEnabled)
        assertEquals("20.25.0", reloaded.getProfile(ClientConfigStore.CLIENT_ANDROID).clientVersion)
        assertEquals(
            ClientConfigStore.DEFAULT_VISIONOS.clientVersion,
            reloaded.getProfile(ClientConfigStore.CLIENT_VISIONOS).clientVersion,
        )
    }

    companion object {
        private const val PREFS_NAME = "ktuber_innertube_client_config"
    }
}
