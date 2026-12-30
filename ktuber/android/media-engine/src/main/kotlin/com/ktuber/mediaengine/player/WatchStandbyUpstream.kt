package com.ktuber.mediaengine.player

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import java.io.InterruptedIOException
import java.util.concurrent.CountDownLatch

@OptIn(UnstableApi::class)
internal class WatchStandbyUpstream(cacheOnly: Boolean = true) {
    @Volatile private var blocked = if (cacheOnly) CountDownLatch(1) else null
    @Volatile private var discarded = false
    val isBlocked get() = blocked != null

    fun park() {
        if (!discarded && blocked == null) blocked = CountDownLatch(1)
    }

    fun promote() {
        val previous = blocked
        blocked = null
        previous?.countDown()
    }

    fun discard() {
        discarded = true
        promote()
    }

    private fun awaitPlayback() {
        try {
            while (true) {
                val wait = blocked ?: break
                wait.await()
            }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            throw InterruptedIOException("Watch standby load cancelled")
        }
        if (discarded || Thread.currentThread().isInterrupted) {
            throw InterruptedIOException("Watch standby discarded or interrupted")
        }
    }

    fun wrap(factory: HttpDataSource.Factory): HttpDataSource.Factory = object : HttpDataSource.Factory by factory {
        override fun createDataSource(): HttpDataSource = wrap(factory.createDataSource())
    }

    fun wrap(upstream: HttpDataSource): HttpDataSource = object : HttpDataSource by upstream {
        override fun open(dataSpec: DataSpec): Long {
            awaitPlayback()
            return upstream.open(dataSpec)
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            awaitPlayback()
            return upstream.read(buffer, offset, length)
        }
    }
}
