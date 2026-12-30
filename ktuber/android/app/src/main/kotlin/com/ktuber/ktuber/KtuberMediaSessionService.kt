package com.ktuber.ktuber

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.ktuber.mediaengine.player.EngineEventListener
import com.ktuber.mediaengine.player.EngineSessionPlayer
import com.ktuber.mediaengine.player.KtuberEngineHolder
import com.ktuber.mediaengine.player.KtuberMedia3Engine

@OptIn(UnstableApi::class)
class KtuberMediaSessionService : MediaSessionService(), EngineEventListener {

    private var engine: KtuberMedia3Engine? = null
    private var mediaSession: MediaSession? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val foregroundRetention = ForegroundRetentionPolicy()
    private val recheckForegroundRetention = Runnable {
        val session = mediaSession ?: return@Runnable
        if (!isSessionAdded(session)) return@Runnable
        val player = session.player
        val shouldRun = shouldRunNotificationInForeground(player)
        onUpdateNotification(session, shouldRun)
    }

    override fun onCreate() {
        super.onCreate()
        setListener(
            object : Listener {
                override fun onForegroundServiceStartNotAllowedException() {
                    foregroundRetention.onForegroundStartDenied()
                    mainHandler.removeCallbacks(recheckForegroundRetention)
                    Log.w(
                        TAG,
                        "ForegroundServiceStartNotAllowedException suppressed (API ${Build.VERSION.SDK_INT}); " +
                            "skipping foreground promotion safely",
                    )
                }
            },
        )
        val sharedEngine = KtuberEngineHolder.getOrCreate(applicationContext)
        engine = sharedEngine
        sharedEngine.addListener(this)
        val player = sharedEngine.getOrCreatePlayer(KtuberMedia3Engine.SLOT_MAIN)
        mediaSession = buildMediaSession(player)
        activeInstance = this
    }

    override fun onUpdateNotification(session: MediaSession, startInForegroundRequired: Boolean) {
        if (startInForegroundRequired) {
            mainHandler.removeCallbacks(recheckForegroundRetention)
            foregroundRetention.onForegroundPromoted()
            super.onUpdateNotification(session, true)
            return
        }
        val phase = engine?.foregroundRetentionPhase(KtuberMedia3Engine.SLOT_MAIN)
            ?: KtuberMedia3Engine.ForegroundRetentionPhase.NONE
        val remainingMs = foregroundRetention.evaluateRetentionDelayMs(
            nowMs = SystemClock.uptimeMillis(),
            phase = phase,
        )
        mainHandler.removeCallbacks(recheckForegroundRetention)
        if (remainingMs > 0L) {
            mainHandler.postDelayed(recheckForegroundRetention, remainingMs)
            return
        }
        foregroundRetention.onDemoted()
        super.onUpdateNotification(session, false)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? {
        if (mediaSession == null) {
            val sharedEngine = engine ?: KtuberEngineHolder.getOrCreate(applicationContext).also {
                engine = it
                it.addListener(this)
            }
            val player = sharedEngine.getOrCreatePlayer(KtuberMedia3Engine.SLOT_MAIN)
            mediaSession = buildMediaSession(player)
        }
        return mediaSession
    }

    override fun onEngineEvent(event: Map<String, Any?>) {
        if (!foregroundRetention.isRetaining) return
        if (event["slot"] != KtuberMedia3Engine.SLOT_MAIN || event["type"] != "state") return
        val status = event["status"] as? String ?: return
        if (status == KtuberMedia3Engine.STATUS_ERROR ||
            status == KtuberMedia3Engine.STATUS_IDLE ||
            status == KtuberMedia3Engine.STATUS_PAUSED
        ) {
            val check = Runnable {
                val session = mediaSession ?: return@Runnable
                val currentEngine = engine ?: return@Runnable
                if (!foregroundRetention.isRetaining || !isSessionAdded(session)) return@Runnable
                if (currentEngine.foregroundRetentionPhase(KtuberMedia3Engine.SLOT_MAIN) ==
                    KtuberMedia3Engine.ForegroundRetentionPhase.NONE
                ) {
                    mainHandler.removeCallbacks(recheckForegroundRetention)
                    foregroundRetention.onDemoted()
                    super.onUpdateNotification(session, false)
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) check.run() else mainHandler.post(check)
        }
    }

    override fun onQueueCommandsEnabledChanged(enabled: Boolean) {
        val update = Runnable {
            (mediaSession?.player as? EngineSessionPlayer)?.notifyAvailableCommandsChanged()
            refreshNotificationIfRunning()
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            update.run()
        } else {
            mainHandler.post(update)
        }
    }

    override fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {
        if (slot != KtuberMedia3Engine.SLOT_MAIN) return
        mediaSession?.player = queuePlayer(player)
    }

    override fun onSlotPlayerDisposed(slot: String) {
        if (slot != KtuberMedia3Engine.SLOT_MAIN) return
        mainHandler.removeCallbacks(recheckForegroundRetention)
        foregroundRetention.onDemoted()
        mediaSession?.let { session ->
            runCatching { removeSession(session) }
            session.release()
        }
        mediaSession = null
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val currentEngine = engine
        if (currentEngine != null && !currentEngine.isBackgroundPlaybackEnabled()) {
            currentEngine.pause(KtuberMedia3Engine.SLOT_MAIN)
            stopSelf()
            return
        }
        val player = mediaSession?.player
        val retaining = currentEngine != null &&
            currentEngine.foregroundRetentionPhase(KtuberMedia3Engine.SLOT_MAIN) !=
            KtuberMedia3Engine.ForegroundRetentionPhase.NONE
        if (!retaining && (player == null ||
            !player.playWhenReady ||
            player.mediaItemCount == 0 ||
            player.playbackState == Player.STATE_ENDED)
        ) {
            stopSelf()
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(recheckForegroundRetention)
        foregroundRetention.onDemoted()
        if (activeInstance === this) {
            activeInstance = null
        }
        clearListener()
        engine?.removeListener(this)
        engine = null
        mediaSession?.let { session ->
            runCatching { removeSession(session) }
            session.release()
        }
        mediaSession = null
        super.onDestroy()
    }

    private fun queuePlayer(player: ExoPlayer) = EngineSessionPlayer(checkNotNull(engine), player)

    private fun buildMediaSession(player: ExoPlayer): MediaSession {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val sessionActivityPendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        return MediaSession.Builder(this, queuePlayer(player))
            .setId(SESSION_ID)
            .setSessionActivity(sessionActivityPendingIntent)
            .build()
    }

    companion object {
        private const val TAG = "KtuberMediaSessionSvc"
        private const val SESSION_ID = "ktuber_main_media_session"

        @Volatile
        private var activeInstance: KtuberMediaSessionService? = null

        fun hasActiveSession(): Boolean = activeInstance?.mediaSession != null

        internal fun shouldRunNotificationInForeground(player: Player): Boolean =
            player.playWhenReady &&
                (player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING)

        fun refreshNotificationIfRunning() {
            val refresh = Runnable {
                val service = activeInstance ?: return@Runnable
                val session = service.mediaSession ?: return@Runnable
                runCatching {
                    if (service.isSessionAdded(session)) {
                        service.onUpdateNotification(
                            session,
                            shouldRunNotificationInForeground(session.player),
                        )
                    }
                }
            }
            if (Looper.myLooper() == Looper.getMainLooper()) {
                refresh.run()
            } else {
                Handler(Looper.getMainLooper()).post(refresh)
            }
        }
    }
}

internal class ForegroundRetentionPolicy(
    private val maxContinuousRetentionMs: Long = MAX_CONTINUOUS_RETENTION_MS,
) {
    private var foregroundActive = false
    private var windowStartMs = 0L
    private var phaseDeadlineMs = 0L
    private var activePhase = KtuberMedia3Engine.ForegroundRetentionPhase.NONE

    val isRetaining: Boolean
        get() = foregroundActive && activePhase != KtuberMedia3Engine.ForegroundRetentionPhase.NONE

    fun onForegroundPromoted() {
        foregroundActive = true
        windowStartMs = 0L
        phaseDeadlineMs = 0L
        activePhase = KtuberMedia3Engine.ForegroundRetentionPhase.NONE
    }

    fun onForegroundStartDenied() {
        onDemoted()
    }

    fun onDemoted() {
        foregroundActive = false
        windowStartMs = 0L
        phaseDeadlineMs = 0L
        activePhase = KtuberMedia3Engine.ForegroundRetentionPhase.NONE
    }

    fun evaluateRetentionDelayMs(
        nowMs: Long,
        phase: KtuberMedia3Engine.ForegroundRetentionPhase,
    ): Long {
        if (!foregroundActive || phase.graceMs <= 0L) {
            onDemoted()
            return 0L
        }
        if (windowStartMs == 0L) {
            windowStartMs = nowMs
        }
        val hardDeadline = windowStartMs + maxContinuousRetentionMs
        if (phase != activePhase || phaseDeadlineMs == 0L) {
            activePhase = phase
            phaseDeadlineMs = minOf(nowMs + phase.graceMs, hardDeadline)
        }
        val remainingMs = phaseDeadlineMs - nowMs
        if (remainingMs <= 0L) {
            onDemoted()
            return 0L
        }
        return remainingMs
    }

    companion object {
        const val MAX_CONTINUOUS_RETENTION_MS = 25_000L
    }
}
