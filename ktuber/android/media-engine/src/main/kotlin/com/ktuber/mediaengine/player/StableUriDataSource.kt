package com.ktuber.mediaengine.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import java.io.IOException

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
