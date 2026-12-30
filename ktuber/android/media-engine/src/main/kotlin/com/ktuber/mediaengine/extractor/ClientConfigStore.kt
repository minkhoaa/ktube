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
    val requiresVisitorData: Boolean = false,
    val supportsWebPoToken: Boolean = false,
    val hasContentRestrictions: Boolean = false,
    val supportsSabr: Boolean = false,
) {
    val clientUsedLabel: String
        get() = "${clientName}_${clientVersion.replace('.', '_')}"
}

class ClientConfigStore(
    context: Context? = null,
    private val onProfileChanged: () -> Unit = {},
) {
    @Volatile var profileRevision: Long = 0L
        private set

    val configRevision: Long
        get() = profileRevision

    @Volatile private var sabrEnabledValue: Boolean = false

    val sabrEnabled: Boolean
        get() {
            ensureSharedPreferencesRestored()
            return sabrEnabledValue
        }

    private val roleOrderOverrides = ConcurrentHashMap<PlaybackRole, List<String>>()

    private val profileRevisionsByClient = ConcurrentHashMap<String, Long>()
    private val appContext: Context? = context?.applicationContext
    private val profiles = ConcurrentHashMap<String, InnerTubeClientProfile>()
    private val prefsRestored = AtomicBoolean(context == null)
    @Volatile
    private var prefsRef: SharedPreferences? = null

    init {
        profiles[CLIENT_VISIONOS] = DEFAULT_VISIONOS
        profiles[CLIENT_IOS_PRODUCER] = DEFAULT_IOS_PRODUCER
        profiles[CLIENT_ANDROID] = DEFAULT_ANDROID
        profiles[CLIENT_IOS] = DEFAULT_IOS
        profiles[CLIENT_ANDROID_VR] = DEFAULT_ANDROID_VR
        profiles[CLIENT_MWEB] = DEFAULT_MWEB
        profiles[CLIENT_TVHTML5] = DEFAULT_TVHTML5
    }

    fun getProfileRevision(clientName: String): Long {
        ensureSharedPreferencesRestored()
        return profileRevisionsByClient[clientName] ?: 0L
    }

    fun getProfile(clientName: String): InnerTubeClientProfile {
        ensureSharedPreferencesRestored()
        return profiles[clientName] ?: defaultProfile(clientName)
    }

    private fun defaultProfile(clientName: String): InnerTubeClientProfile = when (clientName) {
        CLIENT_VISIONOS -> DEFAULT_VISIONOS
        CLIENT_IOS_PRODUCER -> DEFAULT_IOS_PRODUCER
        CLIENT_IOS -> DEFAULT_IOS
        CLIENT_ANDROID_VR -> DEFAULT_ANDROID_VR
        CLIENT_MWEB -> DEFAULT_MWEB
        CLIENT_TVHTML5 -> DEFAULT_TVHTML5
        else -> DEFAULT_ANDROID
    }

    fun getProfilesForRole(role: PlaybackRole): List<InnerTubeClientProfile> {
        ensureSharedPreferencesRestored()
        roleOrderOverrides[role]?.takeIf { it.isNotEmpty() }?.let { overrideOrder ->
            return overrideOrder.distinct().mapNotNull { key ->
                if (key in ALL_CLIENTS) getProfile(key) else null
            }.ifEmpty { defaultProfilesForRole(role) }
        }
        return defaultProfilesForRole(role)
    }

    private fun defaultProfilesForRole(role: PlaybackRole): List<InnerTubeClientProfile> {
        return when (role) {
            PlaybackRole.WATCH, PlaybackRole.SHORTS -> listOf(
                getProfile(CLIENT_VISIONOS),
                getProfile(CLIENT_IOS_PRODUCER),
                getProfile(CLIENT_ANDROID),
                getProfile(CLIENT_IOS),
                getProfile(CLIENT_ANDROID_VR),
            )
            PlaybackRole.LIVE -> listOf(
                getProfile(CLIENT_ANDROID),
                getProfile(CLIENT_VISIONOS),
                getProfile(CLIENT_IOS_PRODUCER),
                getProfile(CLIENT_ANDROID_VR),
                getProfile(CLIENT_IOS),
            )
        }
    }

    @Synchronized
    fun setContentCountry(country: String): Boolean {
        ensureSharedPreferencesRestored()
        val gl = country.trim().uppercase()
        if (gl.length != 2 || gl.any { it !in 'A'..'Z' } || profiles[CLIENT_ANDROID]?.gl == gl) return false
        val revision = profileRevision + 1
        for (name in ALL_CLIENTS) {
            profiles[name] = profiles.getValue(name).copy(gl = gl)
            profileRevisionsByClient[name] = revision
        }
        profileRevision = revision
        onProfileChanged()
        return true
    }

    @Synchronized
    fun setSabrEnabled(enabled: Boolean) {
        ensureSharedPreferencesRestored()
        if (sabrEnabledValue == enabled) return
        sabrEnabledValue = enabled
        profileRevision++
        onProfileChanged()
        persistSabrEnabled(enabled)
    }

    @Synchronized
    fun overrideClientSabrSupport(clientName: String, supportsSabr: Boolean) {
        ensureSharedPreferencesRestored()
        if (clientName !in ALL_CLIENTS) return
        val current = getProfile(clientName)
        if (current.supportsSabr == supportsSabr) return
        val updated = current.copy(supportsSabr = supportsSabr)
        profiles[clientName] = updated
        profileRevision++
        profileRevisionsByClient[clientName] = profileRevision
        onProfileChanged()
        persistSabrSupport(clientName, supportsSabr)
    }

    @Synchronized
    fun overrideRoleOrder(role: PlaybackRole, clientNames: List<String>) {
        ensureSharedPreferencesRestored()
        val valid = clientNames.map { it.trim().uppercase() }.filter { it in ALL_CLIENTS }.distinct()
        val existing = roleOrderOverrides[role]
        if (valid.isEmpty()) {
            if (existing == null) return
            roleOrderOverrides.remove(role)
        } else {
            if (existing == valid) return
            roleOrderOverrides[role] = valid
        }
        profileRevision++
        onProfileChanged()
        persistRoleOrder(role, valid)
    }

    @Synchronized
    fun overrideClientVersion(
        clientName: String,
        newVersion: String,
        newUserAgent: String? = null,
    ) {
        ensureSharedPreferencesRestored()
        if (clientName !in ALL_CLIENTS) return
        val cleanVersion = newVersion.trim()
        if (!isValidClientVersion(cleanVersion)) return
        val hasUa = !newUserAgent.isNullOrBlank()
        if (hasUa && !isValidUserAgent(newUserAgent)) return
        val current = getProfile(clientName)
        val updatedUa = if (hasUa) {
            newUserAgent
        } else {
            current.userAgent.replace(current.clientVersion, cleanVersion)
        }
        val updated = current.copy(
            clientVersion = cleanVersion,
            userAgent = updatedUa,
        )
        if (updated == current) return
        profiles[clientName] = updated
        profileRevision++
        profileRevisionsByClient[clientName] = profileRevision
        onProfileChanged()
        persistOverride(clientName, updated)
    }

    @Synchronized
    fun resetRemoteOverrides(): Boolean {
        ensureSharedPreferencesRestored()
        var changed = false
        if (sabrEnabledValue) {
            sabrEnabledValue = false
            changed = true
        }
        if (roleOrderOverrides.isNotEmpty()) {
            roleOrderOverrides.clear()
            changed = true
        }
        val currentGl = profiles[CLIENT_ANDROID]?.gl ?: DEFAULT_ANDROID.gl
        val nextRevision = profileRevision + 1
        for (name in ALL_CLIENTS) {
            val current = profiles[name]
            val base = defaultProfile(name).copy(gl = currentGl)
            if (current != base) {
                profiles[name] = base
                profileRevisionsByClient[name] = nextRevision
                changed = true
            }
        }
        val removedPrefs = removePersistedOverrides()
        if (changed || removedPrefs) {
            profileRevision = nextRevision
            for (name in ALL_CLIENTS) {
                profileRevisionsByClient.putIfAbsent(name, nextRevision)
            }
            onProfileChanged()
            return true
        }
        return false
    }

    @Synchronized
    fun applyRemoteConfigJson(rawJson: String, replace: Boolean = false): Boolean {
        if (rawJson.isBlank() || rawJson.length > MAX_REMOTE_CONFIG_JSON_LENGTH) return false
        val root = MiniJson.parseObjectOrNull(rawJson) ?: return false
        ensureSharedPreferencesRestored()
        var changed = false
        if (replace) {
            if (sabrEnabledValue) {
                sabrEnabledValue = false
                changed = true
            }
            if (roleOrderOverrides.isNotEmpty()) {
                roleOrderOverrides.clear()
                changed = true
            }
            val currentGl = profiles[CLIENT_ANDROID]?.gl ?: DEFAULT_ANDROID.gl
            for (name in ALL_CLIENTS) {
                val base = defaultProfile(name).copy(gl = currentGl)
                if (profiles[name] != base) {
                    profiles[name] = base
                    changed = true
                }
            }
            if (removePersistedOverrides()) {
                changed = true
            }
        }
        var applied = false
        root.bool("sabrEnabled")?.let { enabled ->
            if (sabrEnabledValue != enabled) {
                sabrEnabledValue = enabled
                changed = true
            }
            persistSabrEnabled(enabled)
            applied = true
        }
        root.obj("roleOrder")?.let { orderObj ->
            for (role in PlaybackRole.entries) {
                val arr = orderObj.arr(role.name) ?: continue
                val names = arr.elements.mapNotNull { it.asStringOrNull() }
                    .map { it.trim().uppercase() }
                    .filter { it in ALL_CLIENTS }
                    .distinct()
                if (names.isNotEmpty()) {
                    if (roleOrderOverrides[role] != names) {
                        roleOrderOverrides[role] = names
                        changed = true
                    }
                    persistRoleOrder(role, names)
                    applied = true
                }
            }
        }
        val nextRevision = profileRevision + 1
        for (clientKey in ALL_CLIENTS) {
            val obj = root.obj(clientKey) ?: continue
            val version = obj.str("clientVersion")?.trim()
            val ua = obj.str("userAgent")
            val uaValid = ua.isNullOrBlank() || isValidUserAgent(ua)
            if (version != null && isValidClientVersion(version) && uaValid) {
                val current = profiles.getValue(clientKey)
                val updatedUa = if (!ua.isNullOrBlank()) {
                    ua
                } else {
                    current.userAgent.replace(current.clientVersion, version)
                }
                val updated = current.copy(clientVersion = version, userAgent = updatedUa)
                if (updated != current) {
                    profiles[clientKey] = updated
                    profileRevisionsByClient[clientKey] = nextRevision
                    changed = true
                }
                persistOverride(clientKey, updated)
                applied = true
            }
            obj.bool("supportsSabr")?.let { sabrFlag ->
                val current = profiles.getValue(clientKey)
                if (current.supportsSabr != sabrFlag) {
                    profiles[clientKey] = current.copy(supportsSabr = sabrFlag)
                    profileRevisionsByClient[clientKey] = nextRevision
                    changed = true
                }
                persistSabrSupport(clientKey, sabrFlag)
                applied = true
            }
        }
        if (changed) {
            profileRevision = nextRevision
            if (replace) {
                for (name in ALL_CLIENTS) {
                    profileRevisionsByClient[name] = nextRevision
                }
            }
            onProfileChanged()
        }
        return applied || replace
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
        if (!poToken.isNullOrBlank() && !visitorData.isNullOrBlank()) {
            root["serviceIntegrityDimensions"] = mapOf("poToken" to poToken)
        }
        return MiniJson.stringify(root)
    }

    private fun getOrOpenSharedPreferences(): SharedPreferences? {
        prefsRef?.let { return it }
        val ctx = appContext ?: return null
        return try {
            ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).also { prefsRef = it }
        } catch (_: Throwable) {
            null
        }
    }

    private fun ensureSharedPreferencesRestored() {
        if (prefsRestored.get()) return
        synchronized(this) {
            if (prefsRestored.get()) return
            try {
                val preferences = getOrOpenSharedPreferences()
                if (preferences != null) {
                    restoreOverridesFromSharedPreferences(preferences)
                }
            } catch (_: Throwable) {
            } finally {
                prefsRestored.set(true)
            }
        }
    }

    private fun restoreOverridesFromSharedPreferences(preferences: SharedPreferences) {
        var changed = false
        if (preferences.contains(KEY_SABR_ENABLED)) {
            val savedSabr = preferences.getBoolean(KEY_SABR_ENABLED, false)
            if (sabrEnabledValue != savedSabr) {
                sabrEnabledValue = savedSabr
                profileRevision++
                changed = true
            }
        }
        for (role in PlaybackRole.entries) {
            val key = roleOrderKey(role)
            if (!preferences.contains(key)) continue
            val rawOrder = preferences.getString(key, null) ?: continue
            val names = rawOrder.split(',')
                .map { it.trim().uppercase() }
                .filter { it in ALL_CLIENTS }
                .distinct()
            if (names.isNotEmpty() && roleOrderOverrides[role] != names) {
                roleOrderOverrides[role] = names
                profileRevision++
                changed = true
            }
        }
        for (clientKey in ALL_CLIENTS) {
            val current = profiles[clientKey] ?: continue
            val savedVer = preferences.getString(versionKey(clientKey), null)
                ?.trim()
                ?.takeIf(::isValidClientVersion)
            val savedUa = preferences.getString(userAgentKey(clientKey), null)
                ?.takeIf(::isValidUserAgent)
            val nextVer = savedVer ?: current.clientVersion
            val nextUa = when {
                savedVer != null && savedUa != null -> savedUa
                savedVer != null -> current.userAgent.replace(current.clientVersion, savedVer)
                savedUa != null -> savedUa
                else -> current.userAgent
            }
            val nextSupportsSabr = if (preferences.contains(sabrSupportKey(clientKey))) {
                preferences.getBoolean(sabrSupportKey(clientKey), current.supportsSabr)
            } else {
                current.supportsSabr
            }
            val updated = current.copy(
                clientVersion = nextVer,
                userAgent = nextUa,
                supportsSabr = nextSupportsSabr,
            )
            if (updated != current) {
                profiles[clientKey] = updated
                profileRevision++
                profileRevisionsByClient[clientKey] = profileRevision
                changed = true
            }
        }
        if (changed) {
            onProfileChanged()
        }
    }

    private fun persistOverride(clientName: String, profile: InnerTubeClientProfile) {
        try {
            getOrOpenSharedPreferences()?.edit()
                ?.putString(versionKey(clientName), profile.clientVersion)
                ?.putString(userAgentKey(clientName), profile.userAgent)
                ?.apply()
        } catch (_: Throwable) {
        }
    }

    private fun persistSabrEnabled(enabled: Boolean) {
        try {
            getOrOpenSharedPreferences()?.edit()
                ?.putBoolean(KEY_SABR_ENABLED, enabled)
                ?.apply()
        } catch (_: Throwable) {
        }
    }

    private fun persistSabrSupport(clientName: String, supportsSabr: Boolean) {
        try {
            getOrOpenSharedPreferences()?.edit()
                ?.putBoolean(sabrSupportKey(clientName), supportsSabr)
                ?.apply()
        } catch (_: Throwable) {
        }
    }

    private fun persistRoleOrder(role: PlaybackRole, clientNames: List<String>) {
        try {
            val editor = getOrOpenSharedPreferences()?.edit() ?: return
            val key = roleOrderKey(role)
            if (clientNames.isEmpty()) {
                editor.remove(key)
            } else {
                editor.putString(key, clientNames.joinToString(","))
            }
            editor.apply()
        } catch (_: Throwable) {
        }
    }

    private fun removePersistedOverrides(): Boolean {
        val preferences = getOrOpenSharedPreferences() ?: return false
        val keys = ArrayList<String>()
        if (preferences.contains(KEY_SABR_ENABLED)) {
            keys.add(KEY_SABR_ENABLED)
        }
        for (role in PlaybackRole.entries) {
            val key = roleOrderKey(role)
            if (preferences.contains(key)) {
                keys.add(key)
            }
        }
        for (clientKey in ALL_CLIENTS) {
            val verKey = versionKey(clientKey)
            val uaKey = userAgentKey(clientKey)
            val sabrKey = sabrSupportKey(clientKey)
            if (preferences.contains(verKey)) keys.add(verKey)
            if (preferences.contains(uaKey)) keys.add(uaKey)
            if (preferences.contains(sabrKey)) keys.add(sabrKey)
        }
        if (keys.isEmpty()) return false
        return try {
            val editor = preferences.edit()
            keys.forEach(editor::remove)
            editor.apply()
            true
        } catch (_: Throwable) {
            false
        }
    }

    companion object {
        private const val PREFS_NAME = "ktuber_innertube_client_config"
        private const val KEY_SABR_ENABLED = "sabr_enabled"
        private const val MAX_REMOTE_CONFIG_JSON_LENGTH = 65_536
        private const val MAX_CLIENT_VERSION_LENGTH = 64
        private const val MAX_USER_AGENT_LENGTH = 512

        private fun roleOrderKey(role: PlaybackRole): String = "role_order_${role.name}"
        private fun versionKey(clientName: String): String = "ver_$clientName"
        private fun userAgentKey(clientName: String): String = "ua_$clientName"
        private fun sabrSupportKey(clientName: String): String = "sabr_$clientName"

        internal fun isValidClientVersion(value: String): Boolean {
            if (value.isEmpty() || value.length > MAX_CLIENT_VERSION_LENGTH) return false
            return value.none { ch -> ch.code <= 0x20 || ch.code == 0x7F || ch.isWhitespace() }
        }

        internal fun isValidUserAgent(value: String): Boolean {
            if (value.isEmpty() || value.length > MAX_USER_AGENT_LENGTH) return false
            return value.none { ch -> ch.code < 0x20 || ch.code == 0x7F }
        }

        const val PLAYER_ENDPOINT_URL = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"
        const val CLIENT_VISIONOS = "VISIONOS"
        const val CLIENT_IOS_PRODUCER = "IOS_PRODUCER"
        const val CLIENT_ANDROID = "ANDROID"
        const val CLIENT_IOS = "IOS"
        const val CLIENT_ANDROID_VR = "ANDROID_VR"
        const val CLIENT_MWEB = "MWEB"
        const val CLIENT_TVHTML5 = "TVHTML5"

        private val ALL_CLIENTS = listOf(
            CLIENT_VISIONOS,
            CLIENT_IOS_PRODUCER,
            CLIENT_ANDROID,
            CLIENT_IOS,
            CLIENT_ANDROID_VR,
            CLIENT_MWEB,
            CLIENT_TVHTML5,
        )

        private val CLIENTS_LONGEST_FIRST = ALL_CLIENTS.sortedByDescending { it.length }

        fun resolveClientName(clientUsed: String): String {
            val trimmed = clientUsed.trim().uppercase()
            if (trimmed.isEmpty()) return CLIENT_VISIONOS
            for (name in CLIENTS_LONGEST_FIRST) {
                if (trimmed == name || trimmed.startsWith("${name}_")) {
                    return name
                }
            }
            return trimmed.substringBefore('_')
        }

        val DEFAULT_VISIONOS = InnerTubeClientProfile(
            clientName = CLIENT_VISIONOS,
            clientHeaderId = "101",
            clientVersion = "1.02",
            userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            deviceMake = "Apple",
            deviceModel = "RealityDevice17,1",
            osName = "visionOS",
            osVersion = "26.5.23O471",
            androidSdkVersion = null,
            requiresVisitorData = true,
            supportsWebPoToken = false,
            hasContentRestrictions = true,
            supportsSabr = true,
        )

        val DEFAULT_MWEB = InnerTubeClientProfile(
            clientName = CLIENT_MWEB,
            clientHeaderId = "2",
            clientVersion = "2.20250401.00.00",
            userAgent = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36",
            deviceMake = "Google",
            deviceModel = "Pixel 9",
            osName = "Android",
            osVersion = "15",
            androidSdkVersion = null,
            requiresVisitorData = true,
            supportsWebPoToken = true,
            hasContentRestrictions = false,
            supportsSabr = true,
        )

        val DEFAULT_TVHTML5 = InnerTubeClientProfile(
            clientName = CLIENT_TVHTML5,
            clientHeaderId = "7",
            clientVersion = "7.20250401.00.00",
            userAgent = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version",
            deviceMake = "",
            deviceModel = "",
            osName = "",
            osVersion = "",
            androidSdkVersion = null,
            requiresVisitorData = true,
            supportsWebPoToken = true,
            hasContentRestrictions = false,
            supportsSabr = true,
        )

        val DEFAULT_IOS_PRODUCER = InnerTubeClientProfile(
            clientName = CLIENT_IOS_PRODUCER,
            clientHeaderId = "92",
            clientVersion = "0.147.945",
            userAgent = "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            deviceMake = "Apple",
            deviceModel = "iPhone16,2",
            osName = "iPhone",
            osVersion = "18.3.2.22D82",
            androidSdkVersion = null,
            requiresVisitorData = false,
            supportsWebPoToken = false,
            hasContentRestrictions = false,
        )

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
            requiresVisitorData = false,
            supportsWebPoToken = false,
            hasContentRestrictions = false,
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
            requiresVisitorData = false,
            supportsWebPoToken = false,
            hasContentRestrictions = false,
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
            requiresVisitorData = true,
            supportsWebPoToken = false,
            hasContentRestrictions = true,
        )
    }
}
