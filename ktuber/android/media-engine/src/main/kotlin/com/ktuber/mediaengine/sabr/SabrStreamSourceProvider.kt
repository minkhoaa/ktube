package com.ktuber.mediaengine.sabr

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.source.MediaSource
import com.ktuber.mediaengine.extractor.EngineStreamManifest

/**
 * Phase-2 extension hook for a full YouTube SABR (UMP protobuf) [MediaSource] implementation.
 */
@OptIn(UnstableApi::class)
fun interface SabrMediaSourceFactory {
    fun create(
        serverAbrStreamingUrl: String,
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource?
}

/**
 * Priority-1 provider for YouTube Server-ABR (SABR / UMP) streams.
 *
 * Disabled by default in Phase 1 (controlled by [enabled]); when enabled and paired with a
 * [SabrMediaSourceFactory], intercepts manifests carrying [EngineStreamManifest.serverAbrStreamingUrl].
 * When no UMP factory is wired yet, cleanly returns `null` so [StreamSourceResolver] falls
 * through to Priority 2 ([InMemoryDashStreamSourceProvider]).
 */
@OptIn(UnstableApi::class)
class SabrStreamSourceProvider(
    @Volatile var enabled: Boolean = false,
    private val sabrMediaSourceFactory: SabrMediaSourceFactory? = null,
) : StreamSourceProvider {

    override val priority: Int = 1

    override val providerName: String = "Sabr"

    override fun supports(manifest: EngineStreamManifest): Boolean {
        return enabled && !manifest.serverAbrStreamingUrl.isNullOrBlank()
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

    companion object {
        private const val TAG = "SabrStreamSourceProvider"
    }
}
