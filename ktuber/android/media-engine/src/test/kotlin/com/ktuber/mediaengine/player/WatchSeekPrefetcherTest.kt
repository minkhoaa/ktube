package com.ktuber.mediaengine.player

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.dash.manifest.AdaptationSet
import androidx.media3.exoplayer.dash.manifest.DashManifest
import androidx.media3.exoplayer.dash.manifest.Period
import androidx.media3.exoplayer.dash.manifest.Representation
import androidx.test.core.app.ApplicationProvider
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.mockito.kotlin.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.nio.ByteBuffer
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@UnstableApi
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE)
class WatchSeekPrefetcherTest {
    @get:Rule val temp = TemporaryFolder()
    private lateinit var cache: SimpleCache
    private val manifest = mock<EngineStreamManifest>()
    private val requests = CopyOnWriteArrayList<DataSpec>()
    private val content = ByteArray(1_000_000) { (it % 251).toByte() }
    private val upstream = DataSource.Factory {
        val delegate = ByteArrayDataSource(content)
        object : DataSource by delegate {
            override fun open(dataSpec: DataSpec): Long {
                requests += dataSpec
                return delegate.open(dataSpec)
            }
        }
    }

    @Before fun setUp() {
        cache = SimpleCache(temp.newFolder(), LeastRecentlyUsedCacheEvictor(4L shl 20),
            StandaloneDatabaseProvider(ApplicationProvider.getApplicationContext()))
    }

    @After fun tearDown() = cache.release()

    private fun track(id: String, type: Int): Representation {
        val video = type == C.TRACK_TYPE_VIDEO
        val format = Format.Builder().setId(id)
            .setContainerMimeType(if (video) MimeTypes.VIDEO_MP4 else MimeTypes.AUDIO_MP4)
            .setSampleMimeType(if (video) MimeTypes.VIDEO_H264 else MimeTypes.AUDIO_AAC).build()
        return Representation.SingleSegmentRepresentation.newInstance(
            -1, format, "https://fixture.invalid/$id", 0, 7, 8, 75, emptyList(), "key/$id", content.size.toLong(),
        )
    }

    private fun dash(): DashManifest {
        fun set(type: Int, vararg ids: String) = AdaptationSet(
            type.toLong(), type, ids.map { track(it, type) }, emptyList(), emptyList(), emptyList(),
        )
        val sets = listOf(set(C.TRACK_TYPE_VIDEO, "360", "hd"), set(C.TRACK_TYPE_AUDIO, "en", "vi"))
        return DashManifest(0, 15_000, 0, false, 0, 0, 0, 0, null, null, null, null,
            listOf(Period("p", 0L, sets)))
    }

    private fun seedIndex(id: String, durationMs: Int) {
        val bytes = ByteBuffer.allocate(76).apply {
            putInt(8).putInt(0x66726565)
            putInt(68).putInt(0x73696478).putInt(0).putInt(1).putInt(1_000)
            putInt(0).putInt(0).putInt(3)
            for (size in listOf(113, 217, 700_000)) putInt(size).putInt(durationMs).putInt(0)
        }.array()
        val key = "key/$id"
        val hole = cache.startReadWrite(key, 0, 76)
        try {
            val file = cache.startFile(key, 0, 76)
            file.writeBytes(bytes)
            cache.commitFile(file, 76)
        } finally {
            cache.releaseHoleSpan(hole)
        }
    }

    @Test fun closestVideoSyncAndCoveringDubSegmentShareBoundedCacheSpansWithPlayback() = runBlocking {
        seedIndex("hd", 5_000)
        seedIndex("vi", 9_000)
        val worker = WatchSeekPrefetcher(this, cache, { true }) { upstream }
        worker.start(manifest, dash(), "hd", "vi", 8_400_000).join()
        assertEquals(2, requests.size)
        val video = requests.single { it.key == "key/hd" }
        val audio = requests.single { it.key == "key/vi" }
        assertEquals(76L + 113 + 217, video.position)
        assertEquals(512L * 1024, video.length)
        assertEquals(76L + 113, audio.position)
        assertEquals(217L, audio.length)
        assertTrue(cache.isCached("key/hd", video.position, video.length))
        assertTrue(cache.isCached("key/vi", audio.position, audio.length))
        worker.start(manifest, dash(), "hd", "vi", 10_100_000).join()
        assertEquals("repeat seek uses the same disk spans", 2, requests.size)
    }

    @Test fun ineligibleNetworkMissingIndexAndUnknownTrackNeverOpenMedia() = runBlocking {
        var allowed = false
        seedIndex("hd", 5_000)
        val worker = WatchSeekPrefetcher(this, cache, { allowed }) { upstream }
        worker.start(manifest, dash(), "hd", null, 6_000_000).join()
        allowed = true
        worker.start(manifest, dash(), "360", "vi", 6_000_000).join()
        worker.start(manifest, dash(), "absent", null, 6_000_000).join()
        assertTrue(requests.isEmpty())
        worker.start(manifest, dash(), "hd", "vi", 6_000_000).join()
        assertEquals(217L, requests.single().length)
    }

    @Test fun becomingMeteredAfterIndexLookupPreventsNetworkOpen() = runBlocking {
        seedIndex("hd", 5_000)
        var wifi = true
        val worker = WatchSeekPrefetcher(this, cache, { wifi }) {
            wifi = false
            upstream
        }
        worker.start(manifest, dash(), "hd", null, 6_000_000).join()
        assertFalse(wifi)
        assertTrue(requests.isEmpty())
    }

    @Test fun changingTargetsInterruptsBlockedReadAndReleasesOldCacheHole() = runBlocking {
        seedIndex("hd", 5_000)
        val opened = CountDownLatch(1)
        val closed = CountDownLatch(1)
        val blocked = DataSource.Factory {
            object : DataSource by ByteArrayDataSource(content) {
                override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                    opened.countDown()
                    closed.await(5, TimeUnit.SECONDS)
                    return C.RESULT_END_OF_INPUT
                }
                override fun close() = closed.countDown()
            }
        }
        var first = true
        val worker = WatchSeekPrefetcher(this, cache, { true }) { if (first) blocked else upstream }
        val old = worker.start(manifest, dash(), "hd", null, 5_000_000)
        assertTrue(opened.await(3, TimeUnit.SECONDS))
        first = false
        withTimeout(3_000) { worker.start(manifest, dash(), "hd", null, 10_000_000).join() }
        assertTrue(old.isCancelled)
        assertEquals(0L, closed.count)
        assertEquals(406L, requests.single().position)
        val released = checkNotNull(cache.startReadWriteNonBlocking("key/hd", 189L, 217L))
        assertFalse(released.isCached)
        cache.releaseHoleSpan(released)
    }
}
