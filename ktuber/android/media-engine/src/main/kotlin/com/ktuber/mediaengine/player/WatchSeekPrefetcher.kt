package com.ktuber.mediaengine.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.dash.DashUtil
import androidx.media3.exoplayer.dash.DashWrappingSegmentIndex
import androidx.media3.exoplayer.dash.manifest.DashManifest
import androidx.media3.exoplayer.dash.manifest.Representation
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.IOException
import java.io.InterruptedIOException
import kotlin.coroutines.coroutineContext

@OptIn(UnstableApi::class)
internal class WatchSeekPrefetcher(
    private val scope: CoroutineScope,
    private val cache: Cache,
    private val allowed: (EngineStreamManifest) -> Boolean,
    private val upstream: (EngineStreamManifest) -> DataSource.Factory,
) {
    private val serial = Mutex()
    private var active: Pair<Job, PreloadAbortHandle>? = null

    @Synchronized
    fun cancel(synchronous: Boolean = false) {
        val (job, abort) = active ?: return
        active = null
        if (!job.isCompleted) {
            job.cancel()
            abort.abort(scope, synchronous)
        }
    }

    @Synchronized
    fun start(
        manifest: EngineStreamManifest,
        dash: DashManifest,
        videoTrackId: String,
        audioTrackId: String?,
        targetUs: Long,
    ): Job {
        cancel()
        val abort = PreloadAbortHandle()
        val job = scope.launch(Dispatchers.IO) {
            serial.withLock {
                try {
                    if (!allowed(manifest) || dash.dynamic || dash.periodCount != 1) return@withLock
                    val sets = dash.getPeriod(0).adaptationSets
                    fun findRepresentation(trackType: Int, formatId: String) = sets.asSequence().filter { it.type == trackType }
                        .flatMap { it.representations.asSequence() }.firstOrNull { it.format.id == formatId }
                    val video = findRepresentation(C.TRACK_TYPE_VIDEO, videoTrackId) ?: return@withLock
                    val index = loadCachedSegmentIndex(video, C.TRACK_TYPE_VIDEO) ?: return@withLock
                    val syncUs = resolveClosestSyncTimeUs(index, targetUs)
                    val factory = ResolvingDataSource.Factory(abort.wrap(upstream(manifest))) { spec ->
                        if (!allowed(manifest)) throw InterruptedIOException("Scrub prefetch no longer eligible")
                        spec
                    }
                    coroutineScope {
                        launch {
                            prefetchSegmentRangeIntoCache(video, index, syncUs, VIDEO_BYTES, factory)
                        }
                        val audio = audioTrackId?.let { findRepresentation(C.TRACK_TYPE_AUDIO, it) }
                        if (audio != null) {
                            val audioIndex = loadCachedSegmentIndex(audio, C.TRACK_TYPE_AUDIO)
                            if (audioIndex != null) prefetchSegmentRangeIntoCache(audio, audioIndex, syncUs, AUDIO_BYTES, factory)
                        }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                }
            }
        }
        active = job to abort
        return job
    }

    private fun loadCachedSegmentIndex(representation: Representation, trackType: Int): DashWrappingSegmentIndex? {
        if (representation.cacheKey == null) return null
        val local = CacheDataSource.Factory().setCache(cache).createDataSource()
        val chunks = try {
            DashUtil.loadChunkIndex(local, trackType, representation)
        } catch (_: IOException) {
            null
        } ?: return null
        if (chunks.length == 0) return null
        return DashWrappingSegmentIndex(chunks, representation.presentationTimeOffsetUs)
    }

    private fun resolveClosestSyncTimeUs(segmentIndex: DashWrappingSegmentIndex, targetUs: Long): Long {
        val segment = segmentIndex.getSegmentNum(targetUs, C.TIME_UNSET)
        val before = segmentIndex.getTimeUs(segment)
        val after = if (segment + 1 < segmentIndex.getSegmentCount(C.TIME_UNSET)) segmentIndex.getTimeUs(segment + 1) else before
        return SeekParameters.CLOSEST_SYNC.resolveSeekPositionUs(targetUs, before, after)
    }

    private suspend fun prefetchSegmentRangeIntoCache(
        representation: Representation,
        segmentIndex: DashWrappingSegmentIndex,
        syncUs: Long,
        budgetBytes: Long,
        factory: DataSource.Factory,
    ) {
        val range = segmentIndex.getSegmentUrl(segmentIndex.getSegmentNum(syncUs, C.TIME_UNSET))
        if (range.start < 0 || range.length <= 0) return
        val spec = DashUtil.buildDataSpec(representation, representation.baseUrls.first().url, range, 0, emptyMap())
            .subrange(0, minOf(range.length, budgetBytes))
        val key = spec.key ?: return
        if (cache.isCached(key, spec.position, spec.length)) return
        coroutineContext.ensureActive()
        try {
            runInterruptible {
                val source = CacheDataSource.Factory().setCache(cache)
                    .setUpstreamDataSourceFactory(factory).createDataSourceForDownloading()
                try {
                    source.open(spec)
                    val buffer = ByteArray(32 * 1024)
                    while (source.read(buffer, 0, buffer.size) != C.RESULT_END_OF_INPUT) {
                        if (Thread.currentThread().isInterrupted) break
                    }
                } finally {
                    source.close()
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
        }
    }

    private companion object {
        const val VIDEO_BYTES = 512L * 1024
        const val AUDIO_BYTES = 128L * 1024
    }
}
