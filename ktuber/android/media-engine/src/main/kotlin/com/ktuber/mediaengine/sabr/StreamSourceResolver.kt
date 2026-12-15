package com.ktuber.mediaengine.sabr

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.source.MediaSource
import com.ktuber.mediaengine.extractor.EngineStreamManifest

data class ResolvedStreamSource @OptIn(UnstableApi::class) constructor(
    val mediaSource: MediaSource,
    val providerName: String,
    val priority: Int,
)

/**
 * Waterfall resolver iterating [StreamSourceProvider]s in ascending [StreamSourceProvider.priority]
 * order: SABR (1) -> InMemoryDash (2) -> HlsAndProgressive (3).
 */
@OptIn(UnstableApi::class)
class StreamSourceResolver(
    providers: List<StreamSourceProvider>,
) {
    private val orderedProviders: List<StreamSourceProvider> = providers.sortedBy { it.priority }

    fun resolve(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): ResolvedStreamSource? {
        for (provider in orderedProviders) {
            if (!provider.supports(manifest)) continue
            val source = runCatching {
                provider.createMediaSource(manifest, dataSourceFactory)
            }.onFailure { err ->
                Log.w(
                    TAG,
                    "Provider ${provider.providerName} (priority=${provider.priority}) failed for ${manifest.videoId}: ${err.message}",
                )
            }.getOrNull()

            if (source != null) {
                return ResolvedStreamSource(
                    mediaSource = source,
                    providerName = provider.providerName,
                    priority = provider.priority,
                )
            }
        }
        return null
    }

    companion object {
        private const val TAG = "StreamSourceResolver"
    }
}
