package com.ktuber.mediaengine.sabr

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.source.MediaSource
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.PlaybackIntent

@OptIn(UnstableApi::class)
fun interface SabrMediaSourceFactory {
    fun create(
        serverAbrStreamingUrl: String,
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource?
}

@OptIn(UnstableApi::class)
class SabrStreamSourceProvider(
    @Volatile var enabled: Boolean = false,
    private val enabledProvider: (() -> Boolean)? = null,
    private val sabrMediaSourceFactory: SabrMediaSourceFactory? = null,
) : StreamSourceProvider {

    override val priority: Int = 1

    override val providerName: String = "Sabr"

    private fun isSabrEnabled(): Boolean = enabled || (enabledProvider?.invoke() == true)

    override fun supports(manifest: EngineStreamManifest): Boolean {
        if (!isSabrEnabled() || manifest.serverAbrStreamingUrl.isNullOrBlank()) return false
        if (manifest.isActiveLive || manifest.broadcastLifecycle == BroadcastLifecycle.UNKNOWN) return false
        if (manifest.playbackIntent == PlaybackIntent.SILENT_VIDEO_ALLOWED && manifest.audioStreams.isEmpty()) {
            return false
        }
        return manifest.videoStreams.isNotEmpty() || manifest.audioStreams.isNotEmpty()
    }

    override fun createMediaSource(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource? {
        if (!supports(manifest)) return null
        val sabrUrl = manifest.serverAbrStreamingUrl ?: return null
        val factory = sabrMediaSourceFactory
        if (factory == null) {
            Log.d(
                TAG,
                "SABR flag enabled for ${manifest.videoId} but UMP parser factory is not attached; falling back.",
            )
            return null
        }
        return factory.create(sabrUrl, manifest, dataSourceFactory)
    }

    override fun resolveCandidates(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): List<StreamSourceCandidate> {
        if (!supports(manifest)) return emptyList()
        return listOf(
            StreamSourceCandidate(
                id = "$providerName:${PresentationType.SABR.name}",
                providerName = providerName,
                priority = priority,
                presentationType = PresentationType.SABR,
                isLivePresentation = manifest.isActiveLive,
                createMediaSource = { createMediaSource(manifest, dataSourceFactory) },
            ),
        )
    }

    companion object {
        private const val TAG = "SabrStreamSourceProvider"
    }
}
