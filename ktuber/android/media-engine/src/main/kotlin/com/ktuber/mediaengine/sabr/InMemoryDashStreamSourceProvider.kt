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

        return DashMediaSource.Factory(androidx.media3.exoplayer.dash.DefaultDashChunkSource.Factory(dataSourceFactory),
            MediaUpstreams.plain(dataSourceFactory))
            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
            .createMediaSource(dashManifest, mediaItem)
    }

    override fun resolveCandidates(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): List<StreamSourceCandidate> {
        if (!supports(manifest)) return emptyList()
        return listOf(
            StreamSourceCandidate(
                id = "$providerName:${PresentationType.VOD_IN_MEMORY_DASH.name}",
                providerName = providerName,
                priority = priority,
                presentationType = PresentationType.VOD_IN_MEMORY_DASH,
                isLivePresentation = false,
                createMediaSource = { createMediaSource(manifest, dataSourceFactory) },
            ),
        )
    }
}
