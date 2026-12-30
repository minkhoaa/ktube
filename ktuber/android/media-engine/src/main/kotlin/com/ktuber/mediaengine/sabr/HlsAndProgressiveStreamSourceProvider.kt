package com.ktuber.mediaengine.sabr

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.dash.DefaultDashChunkSource
import androidx.media3.exoplayer.hls.HlsDataSourceFactory
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.PlaybackIntent

@OptIn(UnstableApi::class)
internal class MediaUpstreams(
    private val staticFiles: DataSource.Factory,
    val plainHttp: DataSource.Factory,
) : DataSource.Factory by staticFiles {
    companion object {
        fun plain(factory: DataSource.Factory) = (factory as? MediaUpstreams)?.plainHttp ?: factory
    }
}

@OptIn(UnstableApi::class)
internal class PlaylistUpstreams(factory: DataSource.Factory) : HlsDataSourceFactory {
    private val plain = MediaUpstreams.plain(factory)
    override fun createDataSource(dataType: Int): DataSource = when (dataType) {
        C.DATA_TYPE_MANIFEST, C.DATA_TYPE_DRM -> plain.createDataSource()
        else -> plain.createDataSource()
    }
}

@OptIn(UnstableApi::class)
class HlsAndProgressiveStreamSourceProvider(
    private val codecSelector: HardwareCodecSelector = HardwareCodecSelector(),
    private val preferVietnameseAudioProvider: () -> Boolean = { true },
    private val preferredQualityHeightProvider: () -> Int = { 0 },
) : StreamSourceProvider {

    override val priority: Int = 3

    override val providerName: String = "HlsAndProgressive"

    private fun allowsRemoteDash(manifest: EngineStreamManifest): Boolean =
        (manifest.isActiveLive || manifest.broadcastLifecycle == BroadcastLifecycle.UNKNOWN) &&
            !manifest.dashManifestUrl.isNullOrBlank()

    override fun supports(manifest: EngineStreamManifest): Boolean {
        return !manifest.hlsManifestUrl.isNullOrBlank() ||
            allowsRemoteDash(manifest) ||
            manifest.progressiveStreams.any { it.url.isNotBlank() } ||
            manifest.videoStreams.any { it.url.isNotBlank() } ||
            manifest.audioStreams.any { it.url.isNotBlank() }
    }

    override fun createMediaSource(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource? {
        return resolveCandidates(manifest, dataSourceFactory)
            .firstNotNullOfOrNull { it.createMediaSource() }
    }

    override fun resolveCandidates(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): List<StreamSourceCandidate> {
        val candidates = ArrayList<StreamSourceCandidate>(4)
        val hlsUrl = manifest.hlsManifestUrl?.takeIf { it.isNotBlank() }
        val remoteDashUrl = manifest.dashManifestUrl?.takeIf { it.isNotBlank() }
        val isLiveOrUncertain = manifest.isActiveLive || manifest.broadcastLifecycle == BroadcastLifecycle.UNKNOWN
        val isArchivedLive = manifest.broadcastLifecycle == BroadcastLifecycle.LIVE_ARCHIVED
        val validVideos = manifest.videoStreams.filter { it.url.isNotBlank() }
        val validAudios = manifest.audioStreams.filter { it.url.isNotBlank() }
        val hasValidDashStreams = validVideos.any(InMemoryDashBuilder::hasValidDashRanges) &&
            validAudios.any(InMemoryDashBuilder::hasValidDashRanges)

        var hlsAdded = false
        if (hlsUrl != null && (isLiveOrUncertain || validVideos.isEmpty() || (isArchivedLive && !hasValidDashStreams))) {
            val presentationType = if (isLiveOrUncertain) PresentationType.LIVE_HLS else PresentationType.VOD_HLS
            candidates.add(
                StreamSourceCandidate(
                    id = "$providerName:${presentationType.name}",
                    providerName = providerName,
                    priority = priority,
                    presentationType = presentationType,
                    isLivePresentation = isLiveOrUncertain,
                    createMediaSource = { createHlsSource(manifest.videoId, hlsUrl, dataSourceFactory) },
                ),
            )
            hlsAdded = true
        }

        if (allowsRemoteDash(manifest) && remoteDashUrl != null) {
            candidates.add(
                StreamSourceCandidate(
                    id = "$providerName:${PresentationType.LIVE_REMOTE_DASH.name}",
                    providerName = providerName,
                    priority = priority,
                    presentationType = PresentationType.LIVE_REMOTE_DASH,
                    isLivePresentation = isLiveOrUncertain,
                    createMediaSource = { createRemoteDashSource(manifest.videoId, remoteDashUrl, dataSourceFactory) },
                ),
            )
        }

        if (isLiveOrUncertain) return candidates

        if (validVideos.isNotEmpty() && validAudios.isNotEmpty()) {
            candidates.add(
                StreamSourceCandidate(
                    id = "$providerName:${PresentationType.VOD_MERGED_PROGRESSIVE.name}",
                    providerName = providerName,
                    priority = priority,
                    presentationType = PresentationType.VOD_MERGED_PROGRESSIVE,
                    isLivePresentation = false,
                    createMediaSource = {
                        val bestVideo = pickFallbackVideo(validVideos, preferredQualityHeightProvider())
                        val bestAudio = InMemoryDashBuilder.selectPreferredAudio(
                            manifest,
                            preferVietnameseAudioProvider(),
                        )
                        if (bestVideo != null && bestAudio != null) {
                            val progressiveFactory = ProgressiveMediaSource.Factory(dataSourceFactory)
                                .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
                            val videoSource = progressiveFactory.createMediaSource(
                                buildMediaItem(manifest.videoId, bestVideo),
                            )
                            val audioSource = progressiveFactory.createMediaSource(
                                buildMediaItem(manifest.videoId, bestAudio),
                            )
                            MergingMediaSource( true, videoSource, audioSource)
                        } else {
                            null
                        }
                    },
                ),
            )
        }

        if (hlsUrl != null && !hlsAdded) {
            candidates.add(
                StreamSourceCandidate(
                    id = "$providerName:${PresentationType.VOD_HLS.name}",
                    providerName = providerName,
                    priority = priority,
                    presentationType = PresentationType.VOD_HLS,
                    isLivePresentation = false,
                    createMediaSource = { createHlsSource(manifest.videoId, hlsUrl, dataSourceFactory) },
                ),
            )
        }

        val bestProgressive = manifest.progressiveStreams
            .filter { it.isVideo && it.isAudio && it.url.isNotBlank() }
            .sortedWith(
                compareByDescending<EngineStreamFormat> {
                    HardwareCodecSelector.effectiveResolutionTier(it).coerceAtMost(1080)
                }.thenByDescending { it.bitrate },
            )
            .firstOrNull()
        if (bestProgressive != null) {
            candidates.add(
                StreamSourceCandidate(
                    id = "$providerName:${PresentationType.VOD_MUXED_PROGRESSIVE.name}",
                    providerName = providerName,
                    priority = priority,
                    presentationType = PresentationType.VOD_MUXED_PROGRESSIVE,
                    isLivePresentation = false,
                    createMediaSource = {
                        ProgressiveMediaSource.Factory(dataSourceFactory)
                            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
                            .createMediaSource(buildMediaItem(manifest.videoId, bestProgressive))
                    },
                ),
            )
        }

        val singleStream = when (manifest.playbackIntent) {
            PlaybackIntent.EXPLICIT_AUDIO_ONLY -> InMemoryDashBuilder.selectPreferredAudio(manifest, preferVietnameseAudioProvider())
            PlaybackIntent.SILENT_VIDEO_ALLOWED -> validVideos.firstOrNull()
            PlaybackIntent.VIDEO_AUDIO -> null
        }
        if (candidates.isEmpty() && singleStream != null) {
            val presentationType = if (!singleStream.isVideo && singleStream.isAudio) {
                PresentationType.EXPLICIT_AUDIO_ONLY
            } else {
                PresentationType.SINGLE_STREAM
            }
            candidates.add(
                StreamSourceCandidate(
                    id = "$providerName:${presentationType.name}",
                    providerName = providerName,
                    priority = priority,
                    presentationType = presentationType,
                    isLivePresentation = false,
                    createMediaSource = {
                        ProgressiveMediaSource.Factory(dataSourceFactory)
                            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
                            .createMediaSource(buildMediaItem(manifest.videoId, singleStream))
                    },
                ),
            )
        }

        return candidates
    }

    private fun createRemoteDashSource(
        videoId: String,
        dashUrl: String,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource {
        val mediaItem = MediaItem.Builder()
            .setMediaId(videoId)
            .setUri(dashUrl)
            .setMimeType(MimeTypes.APPLICATION_MPD)
            .build()
        val http = MediaUpstreams.plain(dataSourceFactory)
        return DashMediaSource.Factory(DefaultDashChunkSource.Factory(http), http)
            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
            .createMediaSource(mediaItem)
    }

    private fun createHlsSource(
        videoId: String,
        hlsUrl: String,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource {
        val mediaItem = MediaItem.Builder()
            .setMediaId(videoId)
            .setUri(hlsUrl)
            .setMimeType(MimeTypes.APPLICATION_M3U8)
            .build()
        return HlsMediaSource.Factory(PlaylistUpstreams(dataSourceFactory))
            .setAllowChunklessPreparation(true)
            .setTimestampAdjusterInitializationTimeoutMs(HLS_TIMESTAMP_ADJUSTER_TIMEOUT_MS)
            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
            .createMediaSource(mediaItem)
    }

    companion object {
        internal const val HLS_TIMESTAMP_ADJUSTER_TIMEOUT_MS = 15_000L
    }

    private fun pickFallbackVideo(
        videos: List<EngineStreamFormat>,
        preferredHeight: Int = 0,
    ): EngineStreamFormat? {
        val target = preferredHeight.takeIf { it > 0 } ?: 720
        val profile = codecSelector.getProfile()
        val eligible = InMemoryDashBuilder.filterEligibleVideoStreams(videos, profile)
        val sdrFirst = eligible.filterNot(InMemoryDashBuilder::isHdrOrTenBitStream).ifEmpty { eligible }
        val ranked = codecSelector.selectAndRankVideoStreams(sdrFirst, targetHeight = target, profile = profile)
        if (preferredHeight > 0) {
            return ranked.firstOrNull { HardwareCodecSelector.effectiveResolutionTier(it) == preferredHeight }
                ?: ranked.firstOrNull { HardwareCodecSelector.effectiveResolutionTier(it) in 1..preferredHeight }
                ?: ranked.firstOrNull()
        }
        return ranked.firstOrNull { HardwareCodecSelector.effectiveResolutionTier(it) in 480..1080 }
            ?: ranked.firstOrNull()
    }

    private fun buildMediaItem(videoId: String, stream: EngineStreamFormat): MediaItem {
        val cacheKey = InMemoryDashBuilder.buildCacheKey(videoId, stream)
        return MediaItem.Builder()
            .setMediaId(videoId)
            .setUri(stream.url)
            .setCustomCacheKey(cacheKey)
            .build()
    }
}
