package com.ktuber.ktuber

import android.Manifest
import android.app.PictureInPictureParams
import android.app.PendingIntent
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.graphics.drawable.Icon
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Rect
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Uri
import android.provider.Settings
import kotlin.math.roundToInt
import android.webkit.CookieManager
import android.view.MotionEvent
import android.view.WindowManager
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.Rational
import androidx.annotation.OptIn
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.media3.common.util.UnstableApi
import com.ktuber.mediaengine.host.EngineDeepLinks
import com.ktuber.mediaengine.extractor.PlaybackRole
import com.ktuber.mediaengine.player.KtuberEngineHolder
import com.ktuber.mediaengine.player.KtuberMedia3Engine
import com.ktuber.mediaengine.player.PlayVideoRequest
import com.ktuber.mediaengine.player.WatchGesture
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.cancelChildren

@OptIn(UnstableApi::class)
class MainActivity : FlutterActivity() {

    private val activityScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private var playerPlugin: KtuberPlayerPlugin? = null
    private var systemChannel: MethodChannel? = null
    private var authCookies: MethodChannel? = null

    private fun detachCookieChannel() {
        authCookies?.setMethodCallHandler(null)
        authCookies = null
    }

    @Volatile
    private var autoPipEnabled: Boolean = false

    @Volatile
    private var isMainVideoPlaying: Boolean = false

    @Volatile
    private var hasNativeVideoSize: Boolean = false

    @Volatile
    private var currentVideoWidth: Int = 16

    @Volatile
    private var currentVideoHeight: Int = 9

    @Volatile
    private var sourceRectHint: Rect? = null

    private val pipActionFilter get() = "$packageName.PIP_ACTION"
    private var pipPrevious = false
    private var pipNext = false
    private var pipPlaying: Boolean? = null
    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != pipActionFilter ||
                Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isInPictureInPictureMode
            ) return
            val command = intent.getStringExtra("command")
            if (command == "toggle" || command == "previous" && pipPrevious ||
                command == "next" && pipNext
            ) {
                systemChannel?.invokeMethod("onPipAction", command)
            }
        }
    }

    private var lastNotifiedPipMode: Boolean? = null
    private var notificationPermissionRequested: Boolean = false
    private var restoringActivity = false

    override fun onCreate(savedInstanceState: Bundle?) {
        restoringActivity = savedInstanceState != null
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            ContextCompat.registerReceiver(
                this, pipReceiver, IntentFilter(pipActionFilter), ContextCompat.RECEIVER_NOT_EXPORTED,
            )
        }
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        maybeLaunchBenchmarkFromIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (flutterEngine?.renderer?.isDisplayingFlutterUi == true) {
            maybeLaunchBenchmarkFromIntent(intent)
        }
        val channel = systemChannel ?: return
        val engine = flutterEngine ?: return
        deepLinks.accept(engine, intent) { channel.invokeMethod("onDeepLink", it) }
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_UP) {
            playerPlugin?.recordTouch(WatchGesture(event.downTime, event.eventTime))
        }
        return super.dispatchTouchEvent(event)
    }

    override fun onStop() {
        playerPlugin?.setWatchForeground(false)
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (!isChangingConfigurations && !inPip) {
            KtuberEngineHolder.getOrNull()?.let { engine ->
                if (!engine.isBackgroundPlaybackEnabled()) {
                    engine.pause(KtuberMedia3Engine.SLOT_MAIN)
                }
            }
        }
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        (flutterEngine?.plugins?.get(ConnectivityPlugin::class.java) as? ConnectivityPlugin)?.refresh()
        val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (!isFinishing && !isDestroyed && !inPip) {
            playerPlugin?.setWatchForeground(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            !isInPictureInPictureMode &&
            lastNotifiedPipMode == true
        ) {
            notifyPipModeChanged(false)
        }
        if (!isFinishing && !isDestroyed) {
            refreshAutoPipParams()
        }
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) unregisterReceiver(pipReceiver)
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        detachCookieChannel()
        activityScope.cancel()
        super.onDestroy()
        playerPlugin = null
    }

    override fun provideFlutterEngine(context: android.content.Context): FlutterEngine? =
        detachedDownloadEngine.also {
            detachedDownloadEngine = null
            KtuberDownloadService.onDownloadsIdle = null
        }

    override fun shouldDestroyEngineWithHost(): Boolean = !KtuberDownloadService.hasDownloads

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        detachCookieChannel()
        playerPlugin?.onMainPlaybackChanged = null
        playerPlugin?.onRequestNotificationPermission = null
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        activityScope.coroutineContext.cancelChildren()
        if (KtuberDownloadService.hasDownloads) {
            detachedDownloadEngine = flutterEngine
            KtuberDownloadService.onDownloadsIdle = {
                android.os.Handler(mainLooper).post {
                    if (detachedDownloadEngine === flutterEngine && !KtuberDownloadService.hasDownloads) {
                        detachedDownloadEngine = null
                        KtuberDownloadService.onDownloadsIdle = null
                        flutterEngine.destroy()
                    }
                }
            }
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        detachCookieChannel()
        authCookies = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.ktuber/auth_cookies").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "getYouTubeCookies") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                runCatching {
                    readYouTubeCookies(CookieManager.getInstance()::getCookie)
                }.fold(
                    onSuccess = { headers -> result.success(headers) },
                    onFailure = { result.error("read_failed", "Cookie store unavailable", null) },
                )
            }
        }
        lastNotifiedPipMode = null

        if (!flutterEngine.plugins.has(ConnectivityPlugin::class.java)) {
            flutterEngine.plugins.add(ConnectivityPlugin())
        }

        val plugin = (flutterEngine.plugins.get(KtuberPlayerPlugin::class.java) as? KtuberPlayerPlugin)
            ?: KtuberPlayerPlugin().also { flutterEngine.plugins.add(it) }
        plugin.onMainPlaybackChanged = { isPlaying, width, height ->
            val prevPlaying = isMainVideoPlaying
            val prevWidth = currentVideoWidth
            val prevHeight = currentVideoHeight
            isMainVideoPlaying = isPlaying
            if (width < 0 || height < 0) {
                hasNativeVideoSize = false
                currentVideoWidth = 16
                currentVideoHeight = 9
            } else if (width > 0 && height > 0) {
                hasNativeVideoSize = true
                currentVideoWidth = width
                currentVideoHeight = height
            }
            if (prevPlaying != isMainVideoPlaying || prevWidth != currentVideoWidth || prevHeight != currentVideoHeight) {
                refreshAutoPipParams()
            }
        }
        plugin.onRequestNotificationPermission = {
            requestNotificationPermissionIfNeeded(force = false)
        }
        playerPlugin = plugin

        systemChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_PLAYER_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareText" -> {
                        val text = call.argument<String>("text")
                        if (text.isNullOrBlank()) {
                            result.error("invalid", "Missing text", null)
                        } else {
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, text)
                                putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject"))
                            }
                            result.success(runCatching { startActivity(Intent.createChooser(send, null)) }.isSuccess)
                        }
                    }
                    "openYouTubeVideo" -> {
                        val id = call.arguments as? String
                        if (id == null || !id.matches(Regex("[A-Za-z0-9_-]{11}"))) {
                            result.success(false)
                        } else {
                            val uri = Uri.parse("https://www.youtube.com/watch?v=$id")
                            val opened = runCatching {
                                startActivity(Intent(Intent.ACTION_VIEW, uri).setPackage("com.google.android.youtube"))
                            }.isSuccess || runCatching {
                                val chooser = Intent.createChooser(Intent(Intent.ACTION_VIEW, uri), null)
                                chooser.putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(componentName))
                                startActivity(chooser)
                            }.isSuccess
                            result.success(opened)
                        }
                    }
                    "openUrl" -> {
                        val uri = Uri.parse(call.arguments as? String ?: "")
                        val valid = uri.scheme in listOf("http", "https") && !uri.host.isNullOrEmpty()
                        result.success(valid && runCatching { startActivity(Intent(Intent.ACTION_VIEW, uri)) }.isSuccess)
                    }
                    "getScreenBrightness" -> {
                        val override = window.attributes.screenBrightness
                        val brightness = if (override >= 0f) override.toDouble() else
                            Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0
                        result.success(brightness.coerceIn(0.0, 1.0))
                    }
                    "setScreenBrightness", "setSystemVolume" -> {
                        val level = (call.arguments as? Number)?.toDouble()
                        if (level == null || !level.isFinite()) {
                            result.error("invalid", "Missing level", null)
                        } else {
                            val value = level.coerceIn(0.0, 1.0)
                            if (call.method == "setScreenBrightness") {
                                window.attributes = window.attributes.apply { screenBrightness = value.toFloat() }
                            } else {
                                val audio = getSystemService(AudioManager::class.java)
                                val stream = AudioManager.STREAM_MUSIC
                                audio.setStreamVolume(stream, (value * audio.getStreamMaxVolume(stream)).roundToInt(), 0)
                            }
                            result.success(true)
                        }
                    }
                    "resetScreenBrightness" -> {
                        window.attributes = window.attributes.apply {
                            screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        }
                        result.success(true)
                    }
                    "getSystemVolume" -> {
                        val audio = getSystemService(AudioManager::class.java)
                        val stream = AudioManager.STREAM_MUSIC
                        result.success(audio.getStreamVolume(stream).toDouble() / audio.getStreamMaxVolume(stream).coerceAtLeast(1))
                    }
                    "getInitialDeepLink" -> {
                        result.success(deepLinks.initial(flutterEngine))
                    }
                    "isMeteredNetwork" -> result.success(
                        getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered,
                    )
                    "isInPipMode" -> result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode,
                    )
                    "hasExternalAudio" -> result.success(
                        getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                            .any { device ->
                                when (device.type) {
                                    AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET,
                                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                                    AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE,
                                    AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_HDMI_ARC,
                                    AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER,
                                    AudioDeviceInfo.TYPE_LINE_ANALOG, AudioDeviceInfo.TYPE_HEARING_AID -> true
                                    else -> false
                                }
                            },
                    )
                    "setKeepScreenOn" -> {
                        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.argument<Boolean>("enabled") == true) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(true)
                    }
                    "setBackgroundPlaybackEnabled" -> {
                        KtuberEngineHolder.getOrCreate(this).setBackgroundPlaybackEnabled(
                            call.argument<Boolean>("enabled") == true,
                            detachedRecovery = call.argument<Boolean>("detachedRecovery") == true,
                        )
                        result.success(true)
                    }
                    "isPipSupported" -> {
                        val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                        result.success(supported)
                    }
                    "enterPictureInPicture" -> handleEnterPip(call, result)
                    "setAutoPipEnabled" -> handleSetAutoPip(call, result)
                    "updatePipParams" -> handleSetAutoPip(call, result)
                    "requestNotificationPermission" -> {
                        val force = call.argument<Boolean>("force") ?: false
                        result.success(requestNotificationPermissionIfNeeded(force = force))
                    }
                    "getAppVersionInfo" -> {
                        val info = runCatching {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    PackageManager.PackageInfoFlags.of(0),
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                        }.getOrNull()
                        val rawApkVersionCode = if (info == null) {
                            1
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            info.longVersionCode.toInt()
                        } else {
                            @Suppress("DEPRECATION")
                            info.versionCode
                        }
                        val metaBuildNumber = runCatching {
                            val appInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getApplicationInfo(
                                    packageName,
                                    PackageManager.ApplicationInfoFlags.of(PackageManager.GET_META_DATA.toLong()),
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
                            }
                            appInfo.metaData?.getInt("com.ktuber.BUILD_NUMBER", 0) ?: 0
                        }.getOrDefault(0)
                        val logicalVersionCode = when {
                            metaBuildNumber > 0 -> metaBuildNumber
                            rawApkVersionCode >= 1000 -> rawApkVersionCode % 1000
                            else -> rawApkVersionCode
                        }
                        result.success(
                            mapOf(
                                "versionName" to (info?.versionName ?: "1.0.0"),
                                "versionCode" to logicalVersionCode,
                                "apkVersionCode" to rawApkVersionCode,
                                "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                            ),
                        )
                    }
                    "canInstallPackages" -> {
                        val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls()
                        result.success(allowed)
                    }
                    "openInstallUnknownAppsSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            result.success(runCatching { startActivity(intent) }.isSuccess)
                        } else {
                            result.success(true)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")?.trim().orEmpty()
                        if (path.isEmpty()) {
                            result.error("invalid", "Missing APK path", null)
                        } else {
                            activityScope.dispatchApkInstall(
                                validate = { ApkInstallValidator.validate(applicationContext, path) },
                                attached = { systemChannel === channel && !isFinishing && !isDestroyed },
                                launchInstaller = { apkFile ->
                                    val uri = FileProvider.getUriForFile(
                                        this@MainActivity,
                                        "$packageName.fileprovider",
                                        apkFile,
                                    )
                                    startActivity(Intent(Intent.ACTION_VIEW).apply {
                                        setDataAndType(uri, "application/vnd.android.package-archive")
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    })
                                },
                                success = result::success,
                                error = { code, message -> result.error(code, message, null) },
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
            deepLinks.accept(flutterEngine, intent, restoringActivity) {
                channel.invokeMethod("onDeepLink", it)
            }
        }
    }

    @Suppress("DEPRECATION")
    @Deprecated("Deprecated in Java")
    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode)
        notifyPipModeChanged(isInPictureInPictureMode)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        notifyPipModeChanged(isInPictureInPictureMode)
    }

    private fun notifyPipModeChanged(isInPictureInPictureMode: Boolean) {
        if (lastNotifiedPipMode == isInPictureInPictureMode) return
        lastNotifiedPipMode = isInPictureInPictureMode
        if (isInPictureInPictureMode) {
            playerPlugin?.setWatchForeground(false)
        } else if (!lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) {
            KtuberEngineHolder.getOrNull()?.let { engine ->
                if (!engine.isBackgroundPlaybackEnabled()) {
                    engine.pause(KtuberMedia3Engine.SLOT_MAIN)
                }
            }
        }
        runCatching {
            systemChannel?.invokeMethod(
                "onPipModeChanged",
                mapOf("isInPip" to isInPictureInPictureMode),
            )
        }
        if (!isInPictureInPictureMode) {
            refreshAutoPipParams()
        }
    }

    private fun requestNotificationPermissionIfNeeded(force: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return true
        }
        if (isFinishing || isDestroyed || isInPictureInPictureMode) {
            return false
        }
        val prefs = runCatching {
            getSharedPreferences(PREFS_PERMISSIONS, Context.MODE_PRIVATE)
        }.getOrNull()
        val alreadyAsked = notificationPermissionRequested ||
            (prefs?.getBoolean(KEY_POST_NOTIFICATIONS_REQUESTED, false) == true)
        if (!force && alreadyAsked) {
            return false
        }
        runCatching {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_CODE_POST_NOTIFICATIONS,
            )
        }.onSuccess {
            notificationPermissionRequested = true
            prefs?.edit()?.putBoolean(KEY_POST_NOTIFICATIONS_REQUESTED, true)?.apply()
        }
        return false
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            Log.i(TAG, "POST_NOTIFICATIONS permission result: granted=$granted")
            if (granted) {
                KtuberMediaSessionService.refreshNotificationIfRunning()
            }
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT in Build.VERSION_CODES.O until Build.VERSION_CODES.S &&
            autoPipEnabled &&
            isMainVideoPlaying &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        ) {
            runCatching {
                enterPictureInPictureMode(
                    buildPipParams(
                        width = currentVideoWidth,
                        height = currentVideoHeight,
                        rect = sourceRectHint,
                        autoEnter = false,
                    ),
                )
            }
        }
    }

    private fun handleEnterPip(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            !packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        ) {
            result.success(false)
            return
        }
        try {
            val argWidth = (call.argument<Number>("width"))?.toInt()?.takeIf { it > 0 }
            val argHeight = (call.argument<Number>("height"))?.toInt()?.takeIf { it > 0 }
            val rect = parseRect(call.argument<Map<*, *>>("sourceRect")) ?: sourceRectHint
            val autoEnter = call.argument<Boolean>("autoEnter") ?: (autoPipEnabled && isMainVideoPlaying)

            applyOptionalDartVideoSize(argWidth, argHeight)
            if (rect != null) sourceRectHint = rect

            val params = buildPipParams(
                width = currentVideoWidth,
                height = currentVideoHeight,
                rect = rect,
                autoEnter = autoEnter,
            )
            result.success(enterPictureInPictureMode(params))
        } catch (e: Exception) {
            result.error("PIP_ERROR", e.message, null)
        }
    }

    private fun handleSetAutoPip(call: MethodCall, result: MethodChannel.Result) {
        call.argument<Boolean>("enabled")?.let { autoPipEnabled = it }
        call.argument<Boolean>("previous")?.let { pipPrevious = it }
        call.argument<Boolean>("next")?.let { pipNext = it }
        call.argument<Boolean>("playing")?.let { pipPlaying = it }
        val argWidth = (call.argument<Number>("width"))?.toInt()?.takeIf { it > 0 }
        val argHeight = (call.argument<Number>("height"))?.toInt()?.takeIf { it > 0 }
        applyOptionalDartVideoSize(argWidth, argHeight)
        parseRect(call.argument<Map<*, *>>("sourceRect"))?.let { sourceRectHint = it }
        refreshAutoPipParams()
        result.success(true)
    }

    private fun applyOptionalDartVideoSize(width: Int?, height: Int?) {
        if (width == null || height == null || width <= 0 || height <= 0) return
        val isDefaultLandscapePlaceholder = width == 16 && height == 9
        if (!hasNativeVideoSize || !isDefaultLandscapePlaceholder) {
            currentVideoWidth = width
            currentVideoHeight = height
        }
    }

    private fun refreshAutoPipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        runCatching {
            val params = buildPipParams(
                width = currentVideoWidth,
                height = currentVideoHeight,
                rect = sourceRectHint,
                autoEnter = autoPipEnabled && isMainVideoPlaying,
            )
            setPictureInPictureParams(params)
        }
    }

    private fun buildPipParams(
        width: Int,
        height: Int,
        rect: Rect?,
        autoEnter: Boolean,
    ): PictureInPictureParams {
        val rational = clampPipAspectRatio(width, height)
        val playing = pipPlaying ?: isMainVideoPlaying
        val actions = listOf(
            pipAction(1, "previous", android.R.drawable.ic_media_previous, "Trước", pipPrevious),
            pipAction(
                2, "toggle",
                if (playing) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (playing) "Tạm dừng" else "Phát",
            ),
            pipAction(3, "next", android.R.drawable.ic_media_next, "Tiếp theo", pipNext),
        )
        val builder = PictureInPictureParams.Builder()
            .setActions(actions)
            .setAspectRatio(rational)

        if (rect != null && !rect.isEmpty) {
            builder.setSourceRectHint(rect)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.O)
    private fun pipAction(
        requestCode: Int,
        command: String,
        icon: Int,
        label: String,
        enabled: Boolean = true,
    ): RemoteAction {
        val intent = Intent(pipActionFilter).setPackage(packageName).putExtra("command", command)
        val pending = PendingIntent.getBroadcast(
            this, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return RemoteAction(Icon.createWithResource(this, icon), label, label, pending).apply {
            isEnabled = enabled
        }
    }

    private fun parseRect(map: Map<*, *>?): Rect? {
        if (map == null) return null
        val left = (map["left"] as? Number)?.toInt() ?: return null
        val top = (map["top"] as? Number)?.toInt() ?: return null
        val right = (map["right"] as? Number)?.toInt() ?: return null
        val bottom = (map["bottom"] as? Number)?.toInt() ?: return null
        if (right <= left || bottom <= top) return null
        return Rect(left, top, right, bottom)
    }

    private fun clampPipAspectRatio(width: Int, height: Int): Rational {
        val w = width.coerceAtLeast(1)
        val h = height.coerceAtLeast(1)
        val ratio = w.toDouble() / h.toDouble()
        return when {
            ratio < MIN_PIP_ASPECT_RATIO -> Rational(42, 100)
            ratio > MAX_PIP_ASPECT_RATIO -> Rational(239, 100)
            else -> Rational(w, h)
        }
    }

    private fun maybeLaunchBenchmarkFromIntent(intent: Intent?) {
        val benchVideoId = intent?.getStringExtra(EXTRA_BENCH_VIDEO_ID)?.trim()
        if (benchVideoId.isNullOrEmpty()) return
        intent.removeExtra(EXTRA_BENCH_VIDEO_ID)
        if (!BENCH_VIDEO_ID_REGEX.matches(benchVideoId)) {
            Log.w(BENCH_TAG, "Ignoring invalid bench_video_id intent extra")
            return
        }

        val roleStr = intent.getStringExtra(EXTRA_BENCH_ROLE)?.lowercase()?.trim()
        val role = when (roleStr) {
            "shorts" -> PlaybackRole.SHORTS
            "live" -> PlaybackRole.LIVE
            else -> PlaybackRole.WATCH
        }
        val slot = if (role == PlaybackRole.SHORTS) {
            KtuberMedia3Engine.SLOT_SHORTS
        } else {
            KtuberMedia3Engine.SLOT_MAIN
        }
        val qualityHeight = intent.getIntExtra(EXTRA_BENCH_QUALITY, 0).takeIf { it > 0 }

        activityScope.launch {
            runCatching {
                val engine = KtuberEngineHolder.getOrCreate(applicationContext)
                val textureId = playerPlugin?.ensureSlotSurface(slot)
                if (textureId == null) {
                    engine.initializeSlot(slot)
                }
                val info = engine.playVideo(
                    PlayVideoRequest(
                        slot = slot,
                        videoId = benchVideoId,
                        role = role,
                        preferredQualityHeight = qualityHeight,
                        preferVietnameseAudio = true,
                        autoPlay = true,
                        loop = false,
                    ),
                )
                Log.i(
                    BENCH_TAG,
                    "Benchmark playback started: videoId=$benchVideoId slot=$slot textureId=$textureId client=${info["clientUsed"]} protocol=${info["protocol"]}",
                )
            }.onFailure { err ->
                Log.e(BENCH_TAG, "Benchmark playback failed for $benchVideoId: ${err.message}", err)
            }
        }
    }

    companion object {
        private val deepLinks = EngineDeepLinks<FlutterEngine>()
        private var detachedDownloadEngine: FlutterEngine? = null
        private const val TAG = "KtuberMainActivity"
        private const val SYSTEM_PLAYER_CHANNEL = "com.ktuber/system_player"
        private const val BENCH_TAG = "KTUBER_BENCH"
        private const val EXTRA_BENCH_VIDEO_ID = "bench_video_id"
        private const val EXTRA_BENCH_ROLE = "bench_role"
        private const val EXTRA_BENCH_QUALITY = "bench_quality"
        private const val PREFS_PERMISSIONS = "ktuber_permissions"
        private const val KEY_POST_NOTIFICATIONS_REQUESTED = "post_notifications_requested"
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 1001
        private const val MIN_PIP_ASPECT_RATIO = 0.42
        private const val MAX_PIP_ASPECT_RATIO = 2.39
        private val BENCH_VIDEO_ID_REGEX = Regex("^[A-Za-z0-9_-]{11}$")
    }
}
