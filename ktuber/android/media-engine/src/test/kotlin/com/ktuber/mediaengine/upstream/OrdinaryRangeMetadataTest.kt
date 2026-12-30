package com.ktuber.mediaengine.upstream

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import com.ktuber.mediaengine.potoken.PoTokenProvider
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.mock
import org.mockito.kotlin.verifyNoInteractions
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], manifest = Config.NONE)
class OrdinaryRangeMetadataTest {
    @Test
    fun `ordinary GET preserves DataSpec metadata and reads exactly requested bytes`() {
        assertPassthrough(DataSpec.HTTP_METHOD_GET, null)
    }

    @Test
    fun `ordinary POST preserves DataSpec metadata and reads exactly requested bytes`() {
        assertPassthrough(DataSpec.HTTP_METHOD_POST, byteArrayOf(9, 8, 7))
    }

    private fun assertPassthrough(method: Int, body: ByteArray?) {
        val payload = ByteArray(32) { it.toByte() }
        val fakeUpstream = FiniteHttpDataSource(payload)
        val tokenProvider = mock<PoTokenProvider>()
        val source = YouTubeRangeDataSourceFactory(
            upstreamFactory = object : HttpDataSource.Factory {
                override fun createDataSource(): HttpDataSource = fakeUpstream
                override fun setDefaultRequestProperties(
                    defaultRequestProperties: MutableMap<String, String>,
                ): HttpDataSource.Factory = this
            },
            poTokenProvider = tokenProvider,
        ).createDataSource()
        val request = DataSpec.Builder()
            .setUri(Uri.parse("https://example.test/owned-fixture.mp4"))
            .setUriPositionOffset(100L)
            .setPosition(11L)
            .setLength(4L)
            .setHttpMethod(method)
            .setHttpBody(body)
            .setHttpRequestHeaders(mapOf("X-Test-Request" to "fixture"))
            .setKey("owned-fixture")
            .build()

        try {
            assertEquals(4L, source.open(request))
            val actual = fakeUpstream.openedSpecs.single()
            assertEquals(request.uri, actual.uri)
            assertEquals(request.position, actual.position)
            assertEquals(request.length, actual.length)
            assertEquals(request.httpMethod, actual.httpMethod)
            assertEquals(request.httpRequestHeaders, actual.httpRequestHeaders)
            assertEquals(request.key, actual.key)
            if (body == null) {
                assertNull(actual.httpBody)
            } else {
                assertArrayEquals(body, actual.httpBody)
            }
            assertEquals(request.uriPositionOffset, actual.uriPositionOffset)
            @Suppress("DEPRECATION")
            assertEquals(request.absoluteStreamPosition, actual.absoluteStreamPosition)

            val buffer = ByteArray(8)
            assertEquals(4, source.read(buffer, 2, 6))
            assertArrayEquals(payload.copyOfRange(11, 15), buffer.copyOfRange(2, 6))
            assertEquals(C.RESULT_END_OF_INPUT, source.read(buffer, 0, buffer.size))
        } finally {
            source.close()
        }
        assertEquals(1, fakeUpstream.closeCalls)
        verifyNoInteractions(tokenProvider)
    }

    private class FiniteHttpDataSource(private val payload: ByteArray) :
        BaseDataSource( true), HttpDataSource {
        val openedSpecs = ArrayList<DataSpec>()
        var closeCalls = 0
            private set
        private var cursor = 0
        private var end = 0
        private var openedUri: Uri? = null

        override fun open(dataSpec: DataSpec): Long {
            openedSpecs.add(dataSpec)
            openedUri = dataSpec.uri
            cursor = dataSpec.position.toInt()
            end = cursor + dataSpec.length.toInt()
            return (end - cursor).toLong()
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            if (cursor >= end) return C.RESULT_END_OF_INPUT
            val count = minOf(length, end - cursor)
            System.arraycopy(payload, cursor, buffer, offset, count)
            cursor += count
            return count
        }

        override fun getUri(): Uri? = openedUri
        override fun getResponseCode(): Int = 206
        override fun getResponseHeaders(): Map<String, List<String>> = emptyMap()
        override fun setRequestProperty(name: String, value: String) = Unit
        override fun clearRequestProperty(name: String) = Unit
        override fun clearAllRequestProperties() = Unit

        override fun close() {
            closeCalls++
            openedUri = null
            cursor = 0
            end = 0
        }
    }
}
