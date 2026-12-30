package com.ktuber.mediaengine.sabr.cache

import com.ktuber.mediaengine.extractor.BroadcastLifecycle
import com.ktuber.mediaengine.extractor.ClientConfigStore
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.sabr.media3.SabrHttpPostTransport
import com.ktuber.mediaengine.sabr.session.SabrSegmentSink
import com.ktuber.mediaengine.sabr.session.SabrSessionCoordinator
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import com.ktuber.mediaengine.sabr.wire.SabrMediaHeader

data class SabrPrefetchResult(
    val succeeded: Boolean,
    val mediaBytesCached: Long,
    val redirectFollowed: Boolean,
    val cachedSegments: Int,
)

object SabrPrefetcher {

    fun prefetchInitialSegments(
        manifest: EngineStreamManifest,
        clientConfigStore: ClientConfigStore,
        segmentCache: SabrSegmentCache,
        transport: SabrHttpPostTransport,
        selectedVideo: EngineStreamFormat?,
        selectedAudio: EngineStreamFormat?,
        resumePositionMs: Long = 0L,
        shouldCancel: () -> Boolean = { false },
    ): SabrPrefetchResult {
        if (manifest.serverAbrStreamingUrl.isNullOrBlank()) {
            return SabrPrefetchResult(false, 0L, false, 0)
        }
        if (manifest.isActiveLive || manifest.broadcastLifecycle == BroadcastLifecycle.UNKNOWN) {
            return SabrPrefetchResult(false, 0L, false, 0)
        }
        if (selectedVideo == null && selectedAudio == null) {
            return SabrPrefetchResult(false, 0L, false, 0)
        }
        val profileKey = ClientConfigStore.resolveClientName(manifest.clientUsed)
        val profile = clientConfigStore.getProfile(profileKey)
        if (!profile.supportsSabr) {
            return SabrPrefetchResult(false, 0L, false, 0)
        }

        val coordinator = SabrSessionCoordinator(
            initialManifest = manifest,
            clientProfile = profile,
            segmentCache = segmentCache,
        )

        var cachedSegments = 0
        val sink = object : SabrSegmentSink {
            override fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) = Unit
            override fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray) {
                cachedSegments++
            }
        }

        return runCatching {
            val url = coordinator.nextRequestUrl()
            val body = coordinator.buildRequestBytes(
                playerTimeMs = resumePositionMs.coerceAtLeast(0L),
                selectedVideo = selectedVideo,
                selectedAudio = selectedAudio,
                isPrefetch = true,
                audioOnly = selectedVideo == null,
            )
            var result = transport.postStream(url, body, shouldCancel) { input ->
                coordinator.processUmpStream(input, sink, shouldCancel)
            }
            var redirectFollowed = false
            if (result.redirectUrl != null && result.mediaBytesReceived == 0L && !shouldCancel()) {
                redirectFollowed = true
                val redirUrl = coordinator.nextRequestUrl()
                val redirBody = coordinator.buildRequestBytes(
                    playerTimeMs = resumePositionMs.coerceAtLeast(0L),
                    selectedVideo = selectedVideo,
                    selectedAudio = selectedAudio,
                    isPrefetch = true,
                    audioOnly = selectedVideo == null,
                )
                result = transport.postStream(redirUrl, redirBody, shouldCancel) { input ->
                    coordinator.processUmpStream(input, sink, shouldCancel)
                }
            }
            SabrPrefetchResult(
                succeeded = cachedSegments > 0,
                mediaBytesCached = result.mediaBytesReceived,
                redirectFollowed = redirectFollowed,
                cachedSegments = cachedSegments,
            )
        }.getOrElse {
            SabrPrefetchResult(false, 0L, false, 0)
        }
    }
}
