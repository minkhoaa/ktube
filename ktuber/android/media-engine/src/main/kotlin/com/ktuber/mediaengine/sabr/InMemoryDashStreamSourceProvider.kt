package com.ktuber.mediaengine.sabr

import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.source.MediaSource
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.EngineStreamManifest

/**
 * Priority-2 provider building an in-memory [androidx.media3.exoplayer.dash.manifest.DashManifest]
 * directly from `initRange` / `indexRange` (zero XML serialization/parsing) and feeding it
 * straight into Media3 [DashMediaSource.Factory].
 */
@OptIn(UnstableApi::class)
class InMemoryDashStreamSourceProvider(
    private val dashBuilder: InMemoryDashBuilder = InMemoryDashBuilder(),
    private val preferredQualityHeightProvider: () -> Int = { 0 },
    private val preferVietnameseAudioProvider: () -> Boolean = { true },
) : StreamSourceProvider {

    override val priority: Int = 2

    override val providerName: String = "InMemoryDash"

    override fun supports(manifest: EngineStreamManifest): Boolean {
        return dashBuilder.canBuild(manifest)
    }

    override fun createMediaSource(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource? {
        val dashManifest = dashBuilder.build(
            manifest = manifest,
            preferredQualityHeight = preferredQualityHeightProvider(),
            preferVietnameseAudio = preferVietnameseAudioProvider(),
        ) ?: return null

        val mediaItem = MediaItem.Builder()
            .setMediaId(manifest.videoId)
            .setMimeType(MimeTypes.APPLICATION_MPD)
            .build()

        return DashMediaSource.Factory(dataSourceFactory)
            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
            .createMediaSource(dashManifest, mediaItem)
    }
}
