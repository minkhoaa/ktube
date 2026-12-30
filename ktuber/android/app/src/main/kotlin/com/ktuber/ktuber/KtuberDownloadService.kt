package com.ktuber.ktuber

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

class KtuberDownloadService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        starting = false
        ensureChannel(this)
        ServiceCompat.startForeground(
            this, PROGRESS_ID, progressNotification(this), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
        )
        if (hasDownloads) {
            if (wakeLock == null) {
                wakeLock = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "KTuber:Downloads")
                    .apply { acquire() }
            }
        } else {
            stopDownloadService()
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopDownloadService()
        onDownloadTimeout?.invoke()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        wakeLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    private fun stopDownloadService() {
        if (instance === this) instance = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    companion object {
        data class Progress(val id: String, val title: String, val percent: Int?)

        private const val CHANNEL = "ktuber_downloads"
        private const val PROGRESS_ID = 6100
        private const val RESULT_ID = 6101
        private val downloads = linkedMapOf<String, Progress>()
        private var instance: KtuberDownloadService? = null
        private var starting = false
        val hasDownloads: Boolean get() = downloads.isNotEmpty()
        var onDownloadsIdle: (() -> Unit)? = null
        var onDownloadTimeout: (() -> Unit)? = null

        fun start(context: Context, progress: Progress) {
            downloads[progress.id] = progress
            if (instance != null || starting) {
                update(progress)
                return
            }
            try {
                ContextCompat.startForegroundService(context, Intent(context, KtuberDownloadService::class.java))
                starting = true
            } catch (error: RuntimeException) {
                downloads.remove(progress.id)
                throw error
            }
        }

        fun update(progress: Progress) {
            if (downloads.replace(progress.id, progress) == null) return
            instance?.let { service ->
                runCatching { NotificationManagerCompat.from(service).notify(PROGRESS_ID, progressNotification(service)) }
            }
        }

        fun stop(context: Context, id: String, status: String?) {
            val task = downloads.remove(id) ?: return
            if (status == "completed" || status == "failed") {
                ensureChannel(context)
                val text = if (status == "completed") "Tải xuống hoàn tất" else "Tải xuống thất bại"
                runCatching {
                    NotificationManagerCompat.from(context).notify(
                        RESULT_ID,
                        createNotificationBuilder(context, task.title).setContentText(text).setAutoCancel(true).build(),
                    )
                }
            }
            if (!hasDownloads) {
                instance?.stopDownloadService()
                onDownloadsIdle?.invoke()
            } else {
                update(downloads.values.first())
            }
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= 26) {
                context.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Tải xuống KTuber", NotificationManager.IMPORTANCE_LOW),
                )
            }
        }

        private fun createNotificationBuilder(context: Context, title: String): NotificationCompat.Builder {
            val openApp = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentIntent(openApp)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setOnlyAlertOnce(true)
        }

        private fun progressNotification(context: Context): Notification {
            val task = downloads.values.firstOrNull()
            val percent = task?.percent
            val count = "${downloads.size} mục đang tải"
            return createNotificationBuilder(context, task?.title ?: "Tải xuống KTuber")
                .setContentText(if (percent == null) count else "$percent% · $count")
                .setProgress(100, percent ?: 0, percent == null)
                .setOngoing(true)
                .build()
        }
    }
}
