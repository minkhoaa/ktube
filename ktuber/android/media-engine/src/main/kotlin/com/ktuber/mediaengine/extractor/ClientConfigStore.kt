package com.ktuber.mediaengine.extractor

import android.content.Context
import android.content.SharedPreferences
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

data class InnerTubeClientProfile(
    val clientName: String,
    val clientHeaderId: String,
    val clientVersion: String,
    val userAgent: String,
    val deviceMake: String,
    val deviceModel: String,
    val osName: String,
    val osVersion: String,
    val androidSdkVersion: Int? = null,
    val hl: String = "vi",
    val gl: String = "VN",
    val utcOffsetMinutes: Int = 420,
) {
    val clientUsedLabel: String
        get() = "${clientName}_${clientVersion.replace('.', '_')}"
}

/**
 * Runtime / remote-configurable InnerTube client profile store.
 * Allows updating `clientVersion` / `userAgent` remotely (via JSON or direct override)
 * without modifying extractor logic or shipping a new APK.
 */
class ClientConfigStore(
    context: Context? = null,
) {
    private val appContext: Context? = context?.applicationContext
    private val profiles = ConcurrentHashMap<String, InnerTubeClientProfile>()
    private val prefsRestored = AtomicBoolean(context == null)
    @Volatile
    private var prefsRef: SharedPreferences? = null

    init {
        profiles[CLIENT_ANDROID] = DEFAULT_ANDROID
        profiles[CLIENT_IOS] = DEFAULT_IOS
        profiles[CLIENT_ANDROID_VR] = DEFAULT_ANDROID_VR
    }

    fun getProfile(clientName: String): InnerTubeClientProfile {
        ensurePrefsRestored()
        return profiles[clientName] ?: when (clientName) {
            CLIENT_IOS -> DEFAULT_IOS
            CLIENT_ANDROID_VR -> DEFAULT_ANDROID_VR
            else -> DEFAULT_ANDROID
        }
    }

    /**
     * Role-split client fallback sequence:
     * - WATCH: ANDROID 20.10.38 -> IOS 20.10.4 -> ANDROID_VR 1.65.10
     *   (preserves all 24 multi-audio dubbed tracks such as `vi.3` + supports VOD & Live).
     * - SHORTS & LIVE: ANDROID_VR 1.65.10 -> ANDROID 20.10.38 -> IOS 20.10.4
     *   (ultra-light 10-14 KB gzip payload, full HLS/DASH URLs for Live).
     */
    fun getProfilesForRole(role: PlaybackRole): List<InnerTubeClientProfile> {
        return when (role) {
            PlaybackRole.WATCH -> listOf(
                getProfile(CLIENT_ANDROID),
                getProfile(CLIENT_IOS),
                getProfile(CLIENT_ANDROID_VR),
            )
            PlaybackRole.SHORTS,
            PlaybackRole.LIVE,
            -> listOf(
                getProfile(CLIENT_ANDROID_VR),
                getProfile(CLIENT_ANDROID),
                getProfile(CLIENT_IOS),
            )
        }
    }

    fun overrideClientVersion(
        clientName: String,
        newVersion: String,
        newUserAgent: String? = null,
    ) {
        ensurePrefsRestored()
        val cleanVersion = newVersion.trim()
        if (cleanVersion.isEmpty()) return
        val current = getProfile(clientName)
        val updatedUa = newUserAgent?.takeIf { it.isNotBlank() }
            ?: current.userAgent.replace(current.clientVersion, cleanVersion)
        val updated = current.copy(
            clientVersion = cleanVersion,
            userAgent = updatedUa,
        )
        profiles[clientName] = updated
        persistOverride(clientName, updated)
    }

    /**
     * Applies remote JSON configuration such as:
     * `{"ANDROID":{"clientVersion":"20.11.39"},"IOS":{"clientVersion":"20.11.5"},"ANDROID_VR":{"clientVersion":"1.65.10"}}`
     */
    fun applyRemoteConfigJson(rawJson: String): Boolean {
        val root = MiniJson.parseObjectOrNull(rawJson) ?: return false
        var applied = false
        for (clientKey in listOf(CLIENT_ANDROID, CLIENT_IOS, CLIENT_ANDROID_VR)) {
            val obj = root.obj(clientKey) ?: continue
            val version = obj.str("clientVersion")?.takeIf { it.isNotBlank() } ?: continue
            val ua = obj.str("userAgent")
            overrideClientVersion(clientKey, version, ua)
            applied = true
        }
        return applied
    }

    fun buildPlayerRequestHeaders(
        profile: InnerTubeClientProfile,
        visitorData: String?,
    ): Map<String, String> {
        val headers = LinkedHashMap<String, String>(8)
        headers["Content-Type"] = "application/json"
        headers["Accept-Encoding"] = "gzip"
        headers["User-Agent"] = profile.userAgent
        headers["X-YouTube-Client-Name"] = profile.clientHeaderId
        headers["X-YouTube-Client-Version"] = profile.clientVersion
        headers["Origin"] = "https://www.youtube.com"
        if (!visitorData.isNullOrBlank()) {
            headers["X-Goog-Visitor-Id"] = visitorData
        }
        return headers
    }

    fun buildPlayerRequestBody(
        videoId: String,
        profile: InnerTubeClientProfile,
        visitorData: String?,
        poToken: String?,
    ): String {
        val clientMap = LinkedHashMap<String, Any>(12)
        clientMap["clientName"] = profile.clientName
        clientMap["clientVersion"] = profile.clientVersion
        clientMap["hl"] = profile.hl
        clientMap["gl"] = profile.gl
        clientMap["utcOffsetMinutes"] = profile.utcOffsetMinutes
        clientMap["deviceMake"] = profile.deviceMake
        clientMap["deviceModel"] = profile.deviceModel
        clientMap["osName"] = profile.osName
        clientMap["osVersion"] = profile.osVersion
        if (profile.androidSdkVersion != null) {
            clientMap["androidSdkVersion"] = profile.androidSdkVersion
        }
        if (!visitorData.isNullOrBlank()) {
            clientMap["visitorData"] = visitorData
        }

        val root = LinkedHashMap<String, Any>(6)
        root["videoId"] = videoId
        root["context"] = mapOf("client" to clientMap)
        root["contentCheckOk"] = true
        root["racyCheckOk"] = true
        if (!poToken.isNullOrBlank()) {
            root["serviceIntegrityDimensions"] = mapOf("poToken" to poToken)
        }
        return MiniJson.stringify(root)
    }

    private fun getOrOpenPrefs(): SharedPreferences? {
        prefsRef?.let { return it }
        val ctx = appContext ?: return null
        return try {
            ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).also { prefsRef = it }
        } catch (_: Throwable) {
            null
        }
    }

    private fun ensurePrefsRestored() {
        if (prefsRestored.get()) return
        synchronized(this) {
            if (prefsRestored.get()) return
            try {
                val p = getOrOpenPrefs()
                if (p != null) {
                    restoreOverridesFromPrefs(p)
                }
            } catch (_: Throwable) {
            } finally {
                prefsRestored.set(true)
            }
        }
    }

    private fun restoreOverridesFromPrefs(p: SharedPreferences) {
        for (clientKey in listOf(CLIENT_ANDROID, CLIENT_IOS, CLIENT_ANDROID_VR)) {
            val savedVer = p.getString("ver_$clientKey", null) ?: continue
            val savedUa = p.getString("ua_$clientKey", null)
            val current = profiles[clientKey] ?: continue
            profiles[clientKey] = current.copy(
                clientVersion = savedVer,
                userAgent = savedUa?.takeIf { it.isNotBlank() }
                    ?: current.userAgent.replace(current.clientVersion, savedVer),
            )
        }
    }

    private fun persistOverride(clientName: String, profile: InnerTubeClientProfile) {
        try {
            getOrOpenPrefs()?.edit()
                ?.putString("ver_$clientName", profile.clientVersion)
                ?.putString("ua_$clientName", profile.userAgent)
                ?.apply()
        } catch (_: Throwable) {
        }
    }

    companion object {
        private const val PREFS_NAME = "ktuber_innertube_client_config"

        const val PLAYER_ENDPOINT_URL = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"
        const val CLIENT_ANDROID = "ANDROID"
        const val CLIENT_IOS = "IOS"
        const val CLIENT_ANDROID_VR = "ANDROID_VR"

        val DEFAULT_ANDROID = InnerTubeClientProfile(
            clientName = CLIENT_ANDROID,
            clientHeaderId = "3",
            clientVersion = "20.10.38",
            userAgent = "com.google.android.youtube/20.10.38 (Linux; U; Android 15; vi_VN; Pixel 9) gzip",
            deviceMake = "Google",
            deviceModel = "Pixel 9",
            osName = "Android",
            osVersion = "15",
            androidSdkVersion = 35,
        )

        val DEFAULT_IOS = InnerTubeClientProfile(
            clientName = CLIENT_IOS,
            clientHeaderId = "5",
            clientVersion = "20.10.4",
            userAgent = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X; vi_VN)",
            deviceMake = "Apple",
            deviceModel = "iPhone16,2",
            osName = "iPhone",
            osVersion = "18.3.2.22D82",
            androidSdkVersion = null,
        )

        val DEFAULT_ANDROID_VR = InnerTubeClientProfile(
            clientName = CLIENT_ANDROID_VR,
            clientHeaderId = "28",
            clientVersion = "1.65.10",
            userAgent = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            deviceMake = "Oculus",
            deviceModel = "Quest 3",
            osName = "Android",
            osVersion = "12L",
            androidSdkVersion = 32,
        )
    }
}
