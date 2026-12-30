package com.ktuber.mediaengine.sabr

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import com.ktuber.mediaengine.extractor.EngineStreamManifest

enum class PresentationType {
    SABR,
    LIVE_HLS,
    LIVE_REMOTE_DASH,
    VOD_IN_MEMORY_DASH,
    VOD_MERGED_PROGRESSIVE,
    VOD_HLS,
    VOD_MUXED_PROGRESSIVE,
    EXPLICIT_AUDIO_ONLY,
    SINGLE_STREAM,
}

data class StreamSourceCandidate @OptIn(UnstableApi::class) constructor(
    val id: String,
    val providerName: String,
    val priority: Int,
    val presentationType: PresentationType,
    val isLivePresentation: Boolean,
    val createMediaSource: () -> MediaSource?,
)

@OptIn(UnstableApi::class)
interface StreamSourceProvider {
    val priority: Int

    val providerName: String
        get() = this::class.java.simpleName

    fun supports(manifest: EngineStreamManifest): Boolean

    fun createMediaSource(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): MediaSource?

    fun resolveCandidates(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): List<StreamSourceCandidate> {
        if (!supports(manifest)) return emptyList()
        return listOf(
            StreamSourceCandidate(
                id = "$providerName:DEFAULT",
                providerName = providerName,
                priority = priority,
                presentationType = PresentationType.SINGLE_STREAM,
                isLivePresentation = manifest.isActiveLive,
                createMediaSource = { createMediaSource(manifest, dataSourceFactory) },
            ),
        )
    }
}

@OptIn(UnstableApi::class)
internal object KtuberLoadErrorHandlingPolicy : DefaultLoadErrorHandlingPolicy() {
    override fun getFallbackSelectionFor(
        fallbackOptions: LoadErrorHandlingPolicy.FallbackOptions,
        loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo,
    ): LoadErrorHandlingPolicy.FallbackSelection? {
        if (isExpiredUrl(loadErrorInfo.exception)) {
            val data = loadErrorInfo.mediaLoadData
            if ((data.dataType != C.DATA_TYPE_MEDIA && data.dataType != C.DATA_TYPE_MEDIA_INITIALIZATION) ||
                (data.trackType != C.TRACK_TYPE_VIDEO && data.trackType != C.TRACK_TYPE_AUDIO) ||
                loadErrorInfo.errorCount > 1 || fallbackOptions.numberOfExcludedLocations > 0 ||
                fallbackOptions.numberOfExcludedTracks > 0
            ) return null
        }
        return super.getFallbackSelectionFor(fallbackOptions, loadErrorInfo)
    }

    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        if (isExpiredUrl(loadErrorInfo.exception)) {
            return C.TIME_UNSET
        }
        return super.getRetryDelayMsFor(loadErrorInfo)
    }

    fun extractHttpStatusCode(error: Throwable?): Int? {
        var current = error
        var depth = 0
        while (current != null && depth < 8) {
            if (current is HttpDataSource.InvalidResponseCodeException) {
                return current.responseCode
            }
            current = current.cause
            depth++
        }
        return null
    }

    fun isExpiredUrl(error: Throwable?): Boolean {
        val code = extractHttpStatusCode(error)
        return code == 403 || code == 410
    }
}
