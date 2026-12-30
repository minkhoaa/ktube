package com.ktuber.mediaengine.player

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import com.ktuber.mediaengine.transport.HttpResult
import com.ktuber.mediaengine.transport.TransportRequestPolicy
import com.ktuber.mediaengine.transport.UnifiedHttpEngine
import androidx.test.core.app.ApplicationProvider
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPOutputStream
import kotlin.coroutines.Continuation
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.job
import kotlinx.coroutines.withTimeout
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.mockito.kotlin.never
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.any
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.eq
import org.mockito.kotlin.mock
import org.mockito.kotlin.verify
import org.robolectric.RobolectricTestRunner
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
class LiveManifestPrefetchCacheTest {

    @Test
    fun pickHlsPrefetchVariantUrlsReturnsFirstAndStartup480pAndAudio() {
        val master = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Default",DEFAULT=YES,URI="https://manifest.googlevideo.com/api/manifest/hls_playlist/audio.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=300000,RESOLUTION=256x144
            https://manifest.googlevideo.com/api/manifest/hls_playlist/144p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=854x480
            https://manifest.googlevideo.com/api/manifest/hls_playlist/480p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080
            https://manifest.googlevideo.com/api/manifest/hls_playlist/1080p.m3u8
        """.trimIndent().toByteArray()

        val picked = LiveManifestPrefetchCache.pickHlsPrefetchVariantUrls(master, maxHeight = 480)
        assertEquals(
            listOf(
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/144p.m3u8",
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/480p.m3u8",
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/audio.m3u8",
            ),
            picked,
        )
    }

    private class BlockedResponse(private val text: String) {
        val started = CompletableDeferred<Job>()
        val resume = CountDownLatch(1)

        fun respond(caller: Continuation<*>): HttpResult {
            started.complete(caller.context.job)
            resume.await(8, TimeUnit.SECONDS)
            return HttpResult(200, text.toByteArray(), "h2", 1)
        }

        suspend fun finish() {
            resume.countDown()
            withTimeout(3_000) { started.await().join() }
        }
    }

    private val url = "https://example.com/live.m3u8"
    private val staleMaster = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\nhttps://rr1.googlevideo.com/stale.m3u8"

    private fun transport(vararg responses: BlockedResponse): UnifiedHttpEngine {
        val request = AtomicInteger()
        return mock {
            onBlocking { get(any(), any(), any<TransportRequestPolicy>()) }.thenAnswer {
                responses[request.getAndIncrement()].respond(it.rawArguments.last() as Continuation<*>)
            }
        }
    }

    @Test
    fun timeoutRevokesProducerBeforeForegroundRefresh() = runBlocking {
        val old = BlockedResponse("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:100")
        val cache = LiveManifestPrefetchCache(transport(old))
        try {
            cache.prefetchUrl(url, "ua")
            withTimeout(3_000) { old.started.await() }
            val sequence = AtomicInteger(100)
            val upstream = cache.wrap {
                ByteArrayDataSource("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:${sequence.incrementAndGet()}".toByteArray())
            }
            fun refresh(): String {
                val source = upstream.createDataSource()
                try {
                    val data = ByteArray(source.open(DataSpec(Uri.parse(url))).toInt())
                    assertEquals(data.size, source.read(data, 0, data.size))
                    return data.decodeToString()
                } finally {
                    source.close()
                }
            }
            assertEquals("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:101", refresh())
            old.finish()
            assertEquals("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:102", refresh())
        } finally {
            old.resume.countDown()
            cache.release()
        }
    }

    @Test
    fun clearPreventsOldMasterOverwritingReplacementOrSchedulingChildren(): Unit = runBlocking {
        val old = BlockedResponse(staleMaster)
        val fresh = BlockedResponse("101")
        val http = transport(old, fresh)
        val cache = LiveManifestPrefetchCache(http)
        try {
            cache.prefetchUrl(url, "ua", followHlsVariant = true)
            withTimeout(3_000) { old.started.await() }
            cache.clear()
            cache.prefetchUrl(url, "ua")
            fresh.finish()
            old.finish()
            assertEquals("101", cache.consumeOrJoin(url)?.first?.decodeToString())
            verify(http, never()).prewarmDualSockets(any())
            verify(http, never()).get(eq("https://rr1.googlevideo.com/stale.m3u8"), any(), any())
        } finally {
            old.resume.countDown()
            fresh.resume.countDown()
            cache.release()
        }
    }

    @Test
    fun epochChangeDuringRequestSuppressesMasterAndDependencies(): Unit = runBlocking {
        val epoch = AtomicLong()
        val old = BlockedResponse(staleMaster)
        val http = transport(old)
        val cache = LiveManifestPrefetchCache(http, networkEpochProvider = epoch::get)
        try {
            cache.prefetchUrl(url, "ua", followHlsVariant = true)
            withTimeout(3_000) { old.started.await() }
            epoch.incrementAndGet()
            old.finish()
            assertNull(cache.consumeOrJoin(url))
            verify(http, never()).prewarmDualSockets(any())
            verify(http).get(any(), any(), any())
        } finally {
            old.resume.countDown()
            cache.release()
        }
    }

    @Test
    fun epochReplacementSurvivesOldCompletionAndOnlyOneWaiterConsumesIt() = runBlocking {
        val epoch = AtomicLong()
        val old = BlockedResponse("100")
        val fresh = BlockedResponse("101")
        val joining = CountDownLatch(2)
        val cache = LiveManifestPrefetchCache(transport(old, fresh), networkEpochProvider = {
            if (fresh.started.isCompleted) joining.countDown()
            epoch.get()
        })
        try {
            cache.prefetchUrl(url, "ua")
            withTimeout(3_000) { old.started.await() }
            epoch.incrementAndGet()
            cache.prefetchUrl(url, "ua")
            withTimeout(3_000) { fresh.started.await() }
            old.finish()
            val waiters = List(2) { async(Dispatchers.IO) { cache.consumeOrJoin(url)?.first?.decodeToString() } }
            assertTrue(joining.await(1, TimeUnit.SECONDS))
            fresh.finish()
            assertEquals(listOf("101"), waiters.mapNotNull { it.await() })
        } finally {
            old.resume.countDown()
            fresh.resume.countDown()
            cache.release()
        }
    }

    @Test
    fun releaseUnblocksWaitersAndRejectsFutureLoads() = runBlocking {
        val old = BlockedResponse(staleMaster)
        val http = transport(old)
        val joining = CountDownLatch(1)
        val cache = LiveManifestPrefetchCache(http, networkEpochProvider = {
            if (old.started.isCompleted) joining.countDown()
            0L
        })
        try {
            cache.prefetchUrl(url, "ua", followHlsVariant = true)
            withTimeout(3_000) { old.started.await() }
            val waiter = async(Dispatchers.IO) { cache.consumeOrJoin(url) }
            assertTrue(joining.await(1, TimeUnit.SECONDS))
            cache.release()
            assertNull(withTimeout(1_000) { waiter.await() })
            old.finish()
            cache.prefetchUrl(url, "ua")
            assertNull(cache.consumeOrJoin(url))
            verify(http).get(any(), any(), any())
            verify(http, never()).prewarmDualSockets(any())
        } finally {
            old.resume.countDown()
            cache.release()
        }
    }

    @Test
    fun speculativeTransportLimitsDeclaredChunkedAndDecodedBodiesIndependently() {
        val server = MockWebServer()
        server.start()
        val engine = UnifiedHttpEngine(ApplicationProvider.getApplicationContext(),
            platformEngineFactory = { null }, cronetEngineFactory = { null })
        val cache = LiveManifestPrefetchCache(engine)
        try {
            assertTrue(engine.awaitAsyncInitForTest(2_000))
            val oversized = ByteArray(2 * 1024 * 1024) { 65 }
            val gzip = ByteArrayOutputStream().apply {
                GZIPOutputStream(this).use { it.write(oversized) }
            }.toByteArray()
            server.enqueue(MockResponse().setBody(Buffer().write(oversized)))
            server.enqueue(MockResponse().setChunkedBody(Buffer().write(oversized), 8192))
            server.enqueue(MockResponse().setHeader("Content-Encoding", "gzip").setBody(Buffer().write(gzip)))
            server.enqueue(MockResponse().setBody(Buffer().write(oversized)))
            server.enqueue(MockResponse().setBody("valid"))
            fun load(name: String, segment: Boolean = true): ByteArray? {
                val target = server.url("/$name").toString()
                cache.prefetchUrl(target, "ua", isSegment = segment)
                return cache.consumeOrJoin(target)?.first
            }
            assertNull(load("declared"))
            assertNull(load("chunked"))
            assertNull(load("gzip"))
            assertEquals(oversized.size, load("playlist", segment = false)?.size)
            assertEquals("valid", load("ok")?.decodeToString())
            assertEquals(5, server.requestCount)
        } finally {
            cache.release()
            engine.close()
            server.shutdown()
        }
    }

    @Test
    fun singleConsumeCacheServesOncePrewarmsEdgeHostAndInvalidatesOnEpochChange() = runBlocking {
        val playlistUrl = "https://manifest.googlevideo.com/api/manifest/hls_playlist/test.m3u8"
        val playlistBody = """
            #EXTM3U
            #EXTINF:5.0,
            https://rr4---sn-8qj-nbo66.googlevideo.com/videoplayback/id/abc/sq/100
        """.trimIndent().toByteArray()

        val now = AtomicLong(1_000L)
        val epoch = AtomicLong(1L)
        val httpEngine = mock<UnifiedHttpEngine> {
            onBlocking {
                get(eq(playlistUrl), any(), any<TransportRequestPolicy>())
            } doReturn HttpResult(
                statusCode = 200,
                bodyBytes = playlistBody,
                protocol = "h3",
                elapsedMs = 15L,
            )
        }

        val cache = LiveManifestPrefetchCache(
            httpEngine = httpEngine,
            clockMs = { now.get() },
            ttlMs = 4_000L,
            networkEpochProvider = { epoch.get() },
        )

        try {
            cache.prefetchUrl(playlistUrl, "TestUA", followHlsVariant = false)
            val hit = cache.consumeOrJoin(playlistUrl)
            assertNotNull(hit)
            assertEquals(playlistBody.size, hit!!.first.size)
            verify(httpEngine).prewarmDualSockets("rr4---sn-8qj-nbo66.googlevideo.com")

            assertNull(cache.consumeOrJoin(playlistUrl))

            val upstreamOpens = AtomicInteger(0)
            val fakeUpstream = DataSource.Factory {
                object : DataSource {
                    override fun addTransferListener(transferListener: androidx.media3.datasource.TransferListener) = Unit
                    override fun open(dataSpec: DataSpec): Long {
                        upstreamOpens.incrementAndGet()
                        return 0L
                    }
                    override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                    override fun getUri(): Uri? = null
                    override fun close() = Unit
                }
            }
            val wrapped = cache.wrap(fakeUpstream)
            cache.prefetchUrl(playlistUrl, "TestUA", followHlsVariant = false)
            val ds = wrapped.createDataSource()
            val len = ds.open(DataSpec(Uri.parse(playlistUrl)))
            assertEquals(playlistBody.size.toLong(), len)
            val buf = ByteArray(playlistBody.size)
            val read = ds.read(buf, 0, buf.size)
            assertEquals(playlistBody.size, read)
            assertEquals(C.RESULT_END_OF_INPUT, ds.read(buf, 0, buf.size))
            ds.close()
            assertEquals(0, upstreamOpens.get())

            val ds2 = wrapped.createDataSource()
            ds2.open(DataSpec(Uri.parse(playlistUrl)))
            ds2.close()
            assertEquals(1, upstreamOpens.get())

            cache.prefetchUrl(playlistUrl, "TestUA", followHlsVariant = false)
            Thread.sleep(50L)
            epoch.incrementAndGet()
            assertNull(cache.consumeOrJoin(playlistUrl))
            assertTrue(LiveManifestPrefetchCache.isLivePlaylistUrl(playlistUrl))
        } finally {
            cache.release()
        }
    }

    @Test
    fun pickHlsInitialLiveSegmentUrlSelectsThirdFromEndAndResolvesRelativeUrls() {
        val playlist = """
            #EXTM3U
            #EXT-X-TARGETDURATION:5
            #EXTINF:5.0,
            https://rr1---sn.googlevideo.com/seg/10.ts
            #EXTINF:5.0,
            https://rr1---sn.googlevideo.com/seg/11.ts
            #EXTINF:5.0,
            seg/12.ts
            #EXTINF:5.0,
            seg/13.ts
            #EXTINF:5.0,
            seg/14.ts
        """.trimIndent().toByteArray()

        assertEquals(
            "https://manifest.googlevideo.com/api/manifest/hls_playlist/seg/12.ts",
            LiveManifestPrefetchCache.pickHlsInitialLiveSegmentUrl(
                playlist,
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/360p.m3u8",
            ),
        )

        val shortPlaylist = """
            #EXTM3U
            #EXTINF:5.0,
            https://rr1---sn.googlevideo.com/seg/1.ts
            #EXTINF:5.0,
            https://rr1---sn.googlevideo.com/seg/2.ts
        """.trimIndent().toByteArray()
        assertEquals(
            "https://rr1---sn.googlevideo.com/seg/1.ts",
            LiveManifestPrefetchCache.pickHlsInitialLiveSegmentUrl(shortPlaylist, "https://manifest.googlevideo.com/p.m3u8"),
        )
    }

    @Test
    fun masterPrefetchFollowsStartup360pAndAudioLiveEdgeSegmentsIntoSingleConsumeRamCache() = runBlocking {
        val masterUrl = "https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8"
        val lowUrl = "https://manifest.googlevideo.com/api/manifest/hls_playlist/144p.m3u8"
        val startupUrl = "https://manifest.googlevideo.com/api/manifest/hls_playlist/360p.m3u8"
        val audioUrl = "https://manifest.googlevideo.com/api/manifest/hls_playlist/audio.m3u8"
        val videoSeg102 = "https://rr2---sn.googlevideo.com/videoplayback/id/v/sq/102"
        val audioSeg102 = "https://rr2---sn.googlevideo.com/videoplayback/id/a/sq/102"
        val oversizedSeg = "https://rr2---sn.googlevideo.com/videoplayback/id/big/sq/1"

        val master = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Default",DEFAULT=YES,URI="$audioUrl"
            #EXT-X-STREAM-INF:BANDWIDTH=300000,RESOLUTION=256x144
            $lowUrl
            #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
            $startupUrl
            #EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=854x480
            https://manifest.googlevideo.com/api/manifest/hls_playlist/480p.m3u8
        """.trimIndent().toByteArray()

        val videoChild = """
            #EXTM3U
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/v/sq/100
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/v/sq/101
            #EXTINF:5.0,
            $videoSeg102
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/v/sq/103
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/v/sq/104
        """.trimIndent().toByteArray()

        val audioChild = """
            #EXTM3U
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/a/sq/100
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/a/sq/101
            #EXTINF:5.0,
            $audioSeg102
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/a/sq/103
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/a/sq/104
        """.trimIndent().toByteArray()

        val lowChild = """
            #EXTM3U
            #EXTINF:5.0,
            https://rr2---sn.googlevideo.com/videoplayback/id/144/sq/100
        """.trimIndent().toByteArray()

        val videoBytes = ByteArray(1024) { (it % 127).toByte() }
        val audioBytes = ByteArray(512) { ((it + 3) % 127).toByte() }
        val oversizedBytes = ByteArray(LiveManifestPrefetchCache.MAX_SEGMENT_BYTES + 1)

        val responses = mapOf(
            masterUrl to master,
            lowUrl to lowChild,
            startupUrl to videoChild,
            audioUrl to audioChild,
            videoSeg102 to videoBytes,
            audioSeg102 to audioBytes,
            oversizedSeg to oversizedBytes,
        )

        val httpEngine = mock<UnifiedHttpEngine> {
            onBlocking { get(any(), any(), any<TransportRequestPolicy>()) }.thenAnswer { inv ->
                val url = inv.getArgument<String>(0)
                val policy = inv.getArgument<TransportRequestPolicy>(2)
                val limit = if (url in listOf(videoSeg102, audioSeg102, oversizedSeg)) 1 shl 20 else 2 shl 20
                check(policy.maxResponseBytes == limit && policy.maxDecodedResponseBytes == limit)
                val body = responses[url] ?: ByteArray(0)
                HttpResult(statusCode = if (body.isNotEmpty()) 200 else 404, bodyBytes = body, protocol = "h3", elapsedMs = 5L)
            }
        }

        val cache = LiveManifestPrefetchCache(
            httpEngine = httpEngine,
            clockMs = { 1_000L },
            ttlMs = 4_000L,
            networkEpochProvider = { 1L },
        )
        try {
            assertEquals(360, LiveManifestPrefetchCache.DEFAULT_HLS_STARTUP_MAX_HEIGHT)
            cache.prefetchUrl(masterUrl, "TestUA", followHlsVariant = true)

            val deadline = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(3)
            while (System.nanoTime() < deadline &&
                (!cache.hasEntryOrInFlight(videoSeg102) || !cache.hasEntryOrInFlight(audioSeg102))
            ) {
                Thread.sleep(10L)
            }

            val upstreamOpens = AtomicInteger(0)
            val wrapped = cache.wrap(DataSource.Factory {
                object : DataSource {
                    override fun addTransferListener(transferListener: androidx.media3.datasource.TransferListener) = Unit
                    override fun open(dataSpec: DataSpec): Long {
                        upstreamOpens.incrementAndGet()
                        return 0L
                    }
                    override fun read(buffer: ByteArray, offset: Int, length: Int): Int = C.RESULT_END_OF_INPUT
                    override fun getUri(): Uri? = null
                    override fun close() = Unit
                }
            })

            val vds = wrapped.createDataSource()
            assertEquals(videoBytes.size.toLong(), vds.open(DataSpec(Uri.parse(videoSeg102))))
            val vBuf = ByteArray(videoBytes.size)
            assertEquals(videoBytes.size, vds.read(vBuf, 0, vBuf.size))
            vds.close()
            assertEquals(0, upstreamOpens.get())

            val vds2 = wrapped.createDataSource()
            vds2.open(DataSpec(Uri.parse(videoSeg102)))
            vds2.close()
            assertEquals(1, upstreamOpens.get())

            assertNull(cache.consumeOrJoin(lowUrl))
            assertNull(cache.consumeOrJoin("https://rr2---sn.googlevideo.com/videoplayback/id/144/sq/100"))

            val cachedMaster = cache.consumeOrJoin(masterUrl)
            assertNotNull(cachedMaster)
            val masterText = String(cachedMaster!!.first, Charsets.UTF_8)
            assertTrue(masterText.indexOf(startupUrl) < masterText.indexOf(lowUrl))
            assertTrue(masterText.contains("480p.m3u8"))
            assertNotNull(cache.consumeOrJoin(masterUrl))

            cache.prefetchUrl(oversizedSeg, "TestUA", isSegment = true)
            Thread.sleep(50L)
            assertNull(cache.consumeOrJoin(oversizedSeg))
        } finally {
            cache.release()
        }
    }

    @Test
    fun reorderMasterPromotesLowFpsStartupVariantAndShortTargetDurationPrefetchesTwoSegments() {
        val master = """
            #EXTM3U
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Alt",DEFAULT=NO,URI="https://manifest.googlevideo.com/api/manifest/hls_playlist/audio_alt.m3u8"
            #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Main",DEFAULT=YES,URI="https://manifest.googlevideo.com/api/manifest/hls_playlist/audio_main.m3u8"
            #EXT-X-STREAM-INF:BANDWIDTH=300000,RESOLUTION=256x144,FRAME-RATE=15
            https://manifest.googlevideo.com/api/manifest/hls_playlist/144p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,FRAME-RATE=30
            https://manifest.googlevideo.com/api/manifest/hls_playlist/360p30.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=640x360,FRAME-RATE=60
            https://manifest.googlevideo.com/api/manifest/hls_playlist/360p60.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1920x1080,FRAME-RATE=60
            https://manifest.googlevideo.com/api/manifest/hls_playlist/1080p60.m3u8
        """.trimIndent().toByteArray()

        val reordered = LiveManifestPrefetchCache.reorderMasterM3u8ForStartup(master, maxHeight = 360)
        val plan = LiveManifestPrefetchCache.pickHlsPrefetchPlan(reordered, maxHeight = 360)
        assertEquals(
            listOf(
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/360p30.m3u8",
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/audio_main.m3u8",
            ),
            plan.allUrls,
        )
        assertTrue(String(reordered, Charsets.UTF_8).contains("1080p60.m3u8"))

        val shortTargetPlaylist = """
            #EXTM3U
            #EXT-X-TARGETDURATION:2
            #EXTINF:2.0,
            https://rr1---sn.googlevideo.com/seg/1.ts
            #EXTINF:2.0,
            https://rr1---sn.googlevideo.com/seg/2.ts
            #EXTINF:2.0,
            https://rr1---sn.googlevideo.com/seg/3.ts
            #EXTINF:2.0,
            https://rr1---sn.googlevideo.com/seg/4.ts
        """.trimIndent().toByteArray()
        assertEquals(
            listOf(
                "https://rr1---sn.googlevideo.com/seg/2.ts",
                "https://rr1---sn.googlevideo.com/seg/3.ts",
            ),
            LiveManifestPrefetchCache.pickHlsInitialLiveSegmentUrls(
                shortTargetPlaylist,
                "https://manifest.googlevideo.com/api/manifest/hls_playlist/360p30.m3u8",
            ),
        )
    }
}
