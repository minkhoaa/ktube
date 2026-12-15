package com.ktuber.ktuber

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.ktuber.mediaengine.player.EngineEventListener
import com.ktuber.mediaengine.player.KtuberEngineHolder
import com.ktuber.mediaengine.player.KtuberMedia3Engine

/**
 * Android Foreground Media3 [MediaSessionService] backing real background playback,
 * lockscreen/notification controls, and headset/Bluetooth media keys for KTuber's `"main"` slot.
 */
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

    override fun onSlotPlayerCreated(slot: String, player: ExoPlayer) {
        if (slot != KtuberMedia3Engine.SLOT_MAIN) return
        mediaSession?.player = queuePlayer(player)
    }

    override fun onSlotPlayerDisposed(slot: String) {
        if (slot != KtuberMedia3Engine.SLOT_MAIN) return
        // Detach & release MediaSession BEFORE ExoPlayer is released so MediaSession never
        // holds a dangling reference to a released ExoPlayer instance.
        mediaSession?.let { session ->
            runCatching { removeSession(session) }
            session.release()
        }
        mediaSession = null
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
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

    private fun queuePlayer(player: ExoPlayer) = object : ForwardingPlayer(player) {
        override fun getAvailableCommands(): Player.Commands = super.getAvailableCommands().buildUpon()
            .add(Player.COMMAND_SEEK_TO_NEXT)
            .add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            .add(Player.COMMAND_SEEK_TO_PREVIOUS)
            .add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
            .build()

        override fun isCommandAvailable(command: Int) = availableCommands.contains(command)
        override fun seekToNext() { engine?.sendMediaAction("next") }
        override fun seekToNextMediaItem() = seekToNext()
        override fun seekToPrevious() { engine?.sendMediaAction("previous") }
        override fun seekToPreviousMediaItem() = seekToPrevious()
    }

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

        /**
         * Nudges the active [KtuberMediaSessionService] (if running) to re-post its Media3
         * notification immediately after the user grants `POST_NOTIFICATIONS` on Android 13–16.
         */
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
