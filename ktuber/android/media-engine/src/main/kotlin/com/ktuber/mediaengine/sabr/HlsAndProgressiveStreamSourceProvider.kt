package com.ktuber.mediaengine.sabr

import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.ktuber.mediaengine.dash.HardwareCodecSelector
import com.ktuber.mediaengine.dash.InMemoryDashBuilder
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest

/**
 * Priority-3 fallback provider:
 * 1. Live / HLS streams -> [HlsMediaSource] (with chunkless preparation enabled)
 * 2. Live DASH manifest URL -> [DashMediaSource]
 * 3. Adaptive streams missing `initRange`/`indexRange` -> [MergingMediaSource] (video + audio)
 * 4. Progressive muxed stream -> [ProgressiveMediaSource]
 */
@OptIn(UnstableApi::class)
class HlsAndProgressiveStreamSourceProvider(
    private val codecSelector: HardwareCodecSelector = HardwareCodecSelector(),
    private val preferVietnameseAudioProvider: () -> Boolean = { true },
    private val preferredQualityHeightProvider: () -> Int = { 0 },
) : StreamSourceProvider {

    override val priority: Int = 3

    override val providerName: String = "HlsAndProgressive"

    override fun supports(manifest: EngineStreamManifest): Boolean {
        return !manifest.hlsManifestUrl.isNullOrBlank() ||
            (manifest.isLive && !manifest.dashManifestUrl.isNullOrBlank()) ||
            manifest.progressiveStreams.any { it.url.isNotBlank() } ||
            manifest.videoStreams.any { it.url.isNotBlank() } ||
            manifest.audioStreams.any { it.url.isNotBlank() }
    }

    override fun createMediaSource(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource? {
        // 1. Live or explicit HLS manifest URL.
        val hlsUrl = manifest.hlsManifestUrl?.takeIf { it.isNotBlank() }
        if (hlsUrl != null && (manifest.isLive || manifest.videoStreams.isEmpty())) {
            return createHlsSource(manifest.videoId, hlsUrl, dataSourceFactory)
        }

        // 2. Live DASH manifest URL fallback.
        val liveDashUrl = manifest.dashManifestUrl?.takeIf { it.isNotBlank() }
        if (manifest.isLive && liveDashUrl != null) {
            val mediaItem = MediaItem.Builder()
                .setMediaId(manifest.videoId)
                .setUri(liveDashUrl)
                .setMimeType(MimeTypes.APPLICATION_MPD)
                .build()
            return DashMediaSource.Factory(dataSourceFactory)
                .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
                .createMediaSource(mediaItem)
        }

        // 3. Adaptive video + audio missing DASH byte ranges -> MergingMediaSource.
        val validVideos = manifest.videoStreams.filter { it.url.isNotBlank() }
        val validAudios = manifest.audioStreams.filter { it.url.isNotBlank() }
        if (validVideos.isNotEmpty() && validAudios.isNotEmpty()) {
            val bestVideo = pickFallbackVideo(validVideos, preferredQualityHeightProvider())
            val bestAudio = pickFallbackAudio(validAudios, preferVietnameseAudioProvider())
            if (bestVideo != null && bestAudio != null) {
                val progressiveFactory = ProgressiveMediaSource.Factory(dataSourceFactory)
                    .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
                val videoSource = progressiveFactory.createMediaSource(
                    buildMediaItem(manifest.videoId, bestVideo),
                )
                val audioSource = progressiveFactory.createMediaSource(
                    buildMediaItem(manifest.videoId, bestAudio),
                )
                return MergingMediaSource(/* adjustPeriodTimeOffsets = */ true, videoSource, audioSource)
            }
        }

        // 4. VOD HLS fallback if present.
        if (hlsUrl != null) {
            return createHlsSource(manifest.videoId, hlsUrl, dataSourceFactory)
        }

        // 5. Progressive muxed stream fallback.
        val bestProgressive = manifest.progressiveStreams
            .filter { it.url.isNotBlank() }
            .sortedWith(
                compareByDescending<EngineStreamFormat> {
                    HardwareCodecSelector.effectiveResolutionTier(it).coerceAtMost(1080)
                }.thenByDescending { it.bitrate },
            )
            .firstOrNull()
        if (bestProgressive != null) {
            return ProgressiveMediaSource.Factory(dataSourceFactory)
                .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
                .createMediaSource(buildMediaItem(manifest.videoId, bestProgressive))
        }

        // 6. Single video-only or audio-only stream last resort.
        val singleStream = validVideos.firstOrNull() ?: validAudios.firstOrNull() ?: return null
        return ProgressiveMediaSource.Factory(dataSourceFactory)
            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
            .createMediaSource(buildMediaItem(manifest.videoId, singleStream))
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
        return HlsMediaSource.Factory(dataSourceFactory)
            .setAllowChunklessPreparation(true)
            .setLoadErrorHandlingPolicy(KtuberLoadErrorHandlingPolicy)
            .createMediaSource(mediaItem)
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
        // Prefer <= 1080p for fast progressive-range start.
        return ranked.firstOrNull { HardwareCodecSelector.effectiveResolutionTier(it) in 480..1080 }
            ?: ranked.firstOrNull()
    }

    private fun pickFallbackAudio(
        audios: List<EngineStreamFormat>,
        preferVietnamese: Boolean,
    ): EngineStreamFormat? {
        return audios.sortedWith(
            compareByDescending<EngineStreamFormat> {
                InMemoryDashBuilder.audioPreferenceScore(it, preferVietnamese)
            }.thenByDescending { it.averageBitrate ?: it.bitrate },
        ).firstOrNull()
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
