package com.ktuber.mediaengine.upstream

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.TransferListener
import com.ktuber.mediaengine.potoken.PoTokenProvider
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong

/**
 * Media3 `DataSource.Factory` wrapping an `HttpDataSource.Factory` with bounded GGC range chunking,
 * `&range=start-end&rn=N` URL rewriting, automatic `&pot=<poToken>` injection, and optional `POST x\0`.
 */
@OptIn(UnstableApi::class)
class YouTubeRangeDataSourceFactory(
    private val upstreamFactory: HttpDataSource.Factory,
    private val poTokenProvider: PoTokenProvider,
    private val initialChunkBytes: Long = 256L * 1024L,
    private val subsequentChunkBytes: Long = 2L * 1024L * 1024L,
    private val usePostBody: Boolean = false,
    private val expectedVisitorData: String? = null,
    private val redirectCache: RedirectUrlCache = RedirectUrlCache(),
) : DataSource.Factory {
    private val requestCounter = AtomicLong(0L)

    override fun createDataSource(): DataSource {
        return YouTubeRangeDataSource(
            upstream = upstreamFactory.createDataSource(),
            poTokenProvider = poTokenProvider,
            requestCounter = requestCounter,
            initialChunkBytes = initialChunkBytes,
            subsequentChunkBytes = subsequentChunkBytes,
            usePostBody = usePostBody,
            expectedVisitorData = expectedVisitorData,
            redirectCache = redirectCache,
        )
    }
}

@OptIn(UnstableApi::class)
internal class YouTubeRangeDataSource(
    private val upstream: HttpDataSource,
    private val poTokenProvider: PoTokenProvider,
    requestCounter: AtomicLong,
    initialChunkBytes: Long,
    subsequentChunkBytes: Long,
    usePostBody: Boolean,
    expectedVisitorData: String? = null,
    redirectCache: RedirectUrlCache? = null,
) : DataSource {
    private var baseDataSpec: DataSpec? = null

    private val upstreamAdapter = object : ChunkUpstream {
        override fun open(spec: ChunkRequestSpec): Long {
            val template = baseDataSpec
            val chunkSpecBuilder = template?.buildUpon() ?: DataSpec.Builder()
            val mappedMethod = when (spec.httpMethod) {
                RangeChunkEngine.HTTP_METHOD_GET -> DataSpec.HTTP_METHOD_GET
                RangeChunkEngine.HTTP_METHOD_POST -> DataSpec.HTTP_METHOD_POST
                else -> spec.httpMethod
            }
            val chunkSpec = chunkSpecBuilder
                .setUri(Uri.parse(spec.url))
                .setUriPositionOffset(0L)
                .setPosition(spec.position)
                .setLength(if (spec.length == RangeChunkEngine.LENGTH_UNSET) C.LENGTH_UNSET.toLong() else spec.length)
                .setHttpMethod(mappedMethod)
                .setHttpBody(spec.httpBody)
                .setHttpRequestHeaders(spec.headers)
                .build()

            return try {
                val res = upstream.open(chunkSpec)
                if (res == C.LENGTH_UNSET.toLong()) RangeChunkEngine.LENGTH_UNSET else res
            } catch (e: HttpDataSource.InvalidResponseCodeException) {
                if (e.responseCode == 416) {
                    throw RangeSatisfiabilityException("HTTP 416 Range Not Satisfiable", e)
                }
                throw e
            } catch (e: DataSourceException) {
                if (e.reason == PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE) {
                    throw RangeSatisfiabilityException("Position out of range", e)
                }
                throw e
            }
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            val n = upstream.read(buffer, offset, length)
            return if (n == C.RESULT_END_OF_INPUT) RangeChunkEngine.RESULT_END_OF_INPUT else n
        }

        override val currentUrl: String?
            get() = upstream.uri?.toString()

        override val responseHeaders: Map<String, List<String>>
            get() = upstream.responseHeaders

        override fun close() {
            upstream.close()
        }
    }

    private val engine = RangeChunkEngine(
        upstream = upstreamAdapter,
        requestCounter = requestCounter,
        initialChunkBytes = initialChunkBytes,
        subsequentChunkBytes = subsequentChunkBytes,
        usePostBody = usePostBody,
        poTokenBundleSupplier = { poTokenProvider.getCachedToken() },
        expectedVisitorData = expectedVisitorData,
        redirectCache = redirectCache,
    )

    override fun addTransferListener(transferListener: TransferListener) {
        upstream.addTransferListener(transferListener)
    }

    @Throws(IOException::class)
    override fun open(dataSpec: DataSpec): Long {
        baseDataSpec = dataSpec
        val mappedMethod = when (dataSpec.httpMethod) {
            DataSpec.HTTP_METHOD_GET -> RangeChunkEngine.HTTP_METHOD_GET
            DataSpec.HTTP_METHOD_POST -> RangeChunkEngine.HTTP_METHOD_POST
            else -> dataSpec.httpMethod
        }
        val spec = ChunkRequestSpec(
            url = dataSpec.uri.toString(),
            position = dataSpec.position,
            length = if (dataSpec.length == C.LENGTH_UNSET.toLong()) RangeChunkEngine.LENGTH_UNSET else dataSpec.length,
            httpMethod = mappedMethod,
            httpBody = dataSpec.httpBody,
            headers = dataSpec.httpRequestHeaders,
        )
        val result = engine.open(spec)
        return if (result == RangeChunkEngine.LENGTH_UNSET) C.LENGTH_UNSET.toLong() else result
    }

    @Throws(IOException::class)
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        val n = engine.read(buffer, offset, length)
        return if (n == RangeChunkEngine.RESULT_END_OF_INPUT) C.RESULT_END_OF_INPUT else n
    }

    override fun getUri(): Uri? {
        return engine.currentUrl?.let { Uri.parse(it) }
    }

    override fun getResponseHeaders(): Map<String, List<String>> {
        return engine.responseHeaders
    }

    @Throws(IOException::class)
    override fun close() {
        try {
            engine.close()
        } finally {
            baseDataSpec = null
        }
    }
}
