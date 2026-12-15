package com.ktuber.mediaengine.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import java.io.IOException

/**
 * Upstream [DataSource] decorator placed underneath Media3's [androidx.media3.datasource.cache.CacheDataSource].
 *
 * Why this exists:
 * `YouTubeRangeDataSource.getUri()` returns the rewritten chunk URL (`&range=...&rn=...&pot=...`
 * and an ephemeral `expire=` / IP-bound `ip=` parameter, or a 302 GGC redirect URL). Because that
 * URI differs from `requestDataSpec.uri`, `CacheDataSource.openNextSource()` persists it into
 * `SimpleCache`'s `exo_redir` metadata under the stable `cacheKey`. On every later playback (after
 * URL expiry or a Wi-Fi <-> 4G IP switch), `CacheDataSource.getRedirectedUriOrDefault()` would
 * overwrite the fresh manifest URL with the stale `exo_redir` URL, causing permanent HTTP 403s!
 *
 * Returning the caller's exact `requestDataSpec.uri` from [getUri] guarantees `CacheDataSource`
 * NEVER persists stale/expired/IP-bound YouTube URLs into `exo_redir`, while preserving 100%
 * byte-range cache hits across fresh manifest URLs.
 */
@OptIn(UnstableApi::class)
internal class StableUriDataSourceFactory(
    private val upstreamFactory: DataSource.Factory,
) : DataSource.Factory {
    override fun createDataSource(): DataSource {
        return StableUriDataSource(upstreamFactory.createDataSource())
    }
}

@OptIn(UnstableApi::class)
internal class StableUriDataSource(
    private val upstream: DataSource,
) : DataSource {
    private var openedUri: Uri? = null

    override fun addTransferListener(transferListener: TransferListener) {
        upstream.addTransferListener(transferListener)
    }

    @Throws(IOException::class)
    override fun open(dataSpec: DataSpec): Long {
        openedUri = dataSpec.uri
        return try {
            upstream.open(dataSpec)
        } catch (e: IOException) {
            openedUri = null
            throw e
        }
    }

    @Throws(IOException::class)
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        return upstream.read(buffer, offset, length)
    }

    override fun getUri(): Uri? {
        val opened = openedUri ?: return upstream.uri
        return if (YouTubeUrlRewriter.isGoogleVideoPlaybackUrl(opened.toString())) {
            opened
        } else {
            upstream.uri ?: opened
        }
    }

    override fun getResponseHeaders(): Map<String, List<String>> = upstream.responseHeaders

    @Throws(IOException::class)
    override fun close() {
        try {
            upstream.close()
        } finally {
            openedUri = null
        }
    }
}
