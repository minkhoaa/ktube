package com.ktuber.ktuber

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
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

    override fun onCreate() {
        super.onCreate()
        setListener(
            object : Listener {
                override fun onForegroundServiceStartNotAllowedException() {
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

    override fun onEngineEvent(event: Map<String, Any?>) = Unit

    override fun onQueueCommandsEnabledChanged(enabled: Boolean) {
        val update = Runnable {
            (mediaSession?.player as? EngineSessionPlayer)?.notifyAvailableCommandsChanged()
            refreshNotificationIfRunning()
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            update.run()
        } else {
            Handler(Looper.getMainLooper()).post(update)
        }
    }

    override fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {
        if (slot != KtuberMedia3Engine.SLOT_MAIN) return
        mediaSession?.player = queuePlayer(player)
    }

    override fun onSlotPlayerDisposed(slot: String) {
        if (slot != KtuberMedia3Engine.SLOT_MAIN) return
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
        if (player == null ||
            !player.playWhenReady ||
            player.mediaItemCount == 0 ||
            player.playbackState == Player.STATE_ENDED
        ) {
            stopSelf()
        }
    }

    override fun onDestroy() {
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

        fun refreshNotificationIfRunning() {
            val refresh = Runnable {
                val service = activeInstance ?: return@Runnable
                val session = service.mediaSession ?: return@Runnable
                runCatching {
                    if (service.isSessionAdded(session)) {
                        service.onUpdateNotification(session, session.player.playWhenReady)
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
