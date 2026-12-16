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

/**
 * Pluggable MediaSource provider interface supporting waterfall resolution:
 * Priority 1: SABR (UMP protobuf, feature-flagged / Phase 2 ready)
 * Priority 2: In-Memory DASH (0 XML, instant multi-dub & ABR)
 * Priority 3: HLS / Live DASH / Merging / Progressive fallback
 */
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
}

/** Fail fast on expired URLs so the engine can refresh the manifest immediately. */
@OptIn(UnstableApi::class)
internal object KtuberLoadErrorHandlingPolicy : DefaultLoadErrorHandlingPolicy() {
    override fun getFallbackSelectionFor(
        fallbackOptions: LoadErrorHandlingPolicy.FallbackOptions,
        loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo,
    ): LoadErrorHandlingPolicy.FallbackSelection? =
        if (isExpiredUrl(loadErrorInfo.exception)) null
        else super.getFallbackSelectionFor(fallbackOptions, loadErrorInfo)

    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        if (isExpiredUrl(loadErrorInfo.exception)) {
            return C.TIME_UNSET
        }
        return super.getRetryDelayMsFor(loadErrorInfo)
    }

    fun isExpiredUrl(error: Throwable?): Boolean {
        var current = error
        var depth = 0
        while (current != null && depth < 8) {
            if (current is HttpDataSource.InvalidResponseCodeException &&
                (current.responseCode == 403 || current.responseCode == 410)
            ) {
                return true
            }
            current = current.cause
            depth++
        }
        return false
    }
}
