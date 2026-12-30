package com.ktuber.mediaengine.sabr.session

import com.ktuber.mediaengine.extractor.EngineStreamFormat
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import com.ktuber.mediaengine.extractor.InnerTubeClientProfile
import com.ktuber.mediaengine.potoken.BotGuardChallengeParser
import com.ktuber.mediaengine.sabr.cache.CachedSabrSegment
import com.ktuber.mediaengine.sabr.cache.SabrSegmentCache
import com.ktuber.mediaengine.sabr.wire.FormatInitializationMetadata
import com.ktuber.mediaengine.sabr.wire.MediaCapabilitiesBuilder
import com.ktuber.mediaengine.sabr.wire.NextRequestPolicy
import com.ktuber.mediaengine.sabr.wire.SabrClientAbrState
import com.ktuber.mediaengine.sabr.wire.SabrClientInfo
import com.ktuber.mediaengine.sabr.wire.SabrContextData
import com.ktuber.mediaengine.sabr.wire.SabrContextSendingPolicy
import com.ktuber.mediaengine.sabr.wire.SabrContextUpdate
import com.ktuber.mediaengine.sabr.wire.SabrError
import com.ktuber.mediaengine.sabr.wire.SabrFormatId
import com.ktuber.mediaengine.sabr.wire.SabrMediaHeader
import com.ktuber.mediaengine.sabr.wire.SabrProtoCodec
import com.ktuber.mediaengine.sabr.wire.SabrRedirect
import com.ktuber.mediaengine.sabr.wire.SabrSeek
import com.ktuber.mediaengine.sabr.wire.SabrStreamerContext
import com.ktuber.mediaengine.sabr.wire.StreamProtectionStatus
import com.ktuber.mediaengine.sabr.wire.UmpPartId
import com.ktuber.mediaengine.sabr.wire.UmpPartListener
import com.ktuber.mediaengine.sabr.wire.UmpStreamParser
import com.ktuber.mediaengine.sabr.wire.VideoPlaybackAbrRequest
import com.ktuber.mediaengine.upstream.YouTubeUrlRewriter
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.zip.GZIPInputStream

class SabrSoftBlockedException(message: String) : IOException(message)

class SabrFatalErrorException(
    val errorType: String?,
    val errorCode: Int,
) : IOException("SABR error type=${errorType ?: "unknown"} code=$errorCode")

class SabrRedirectLoopException(message: String) : IOException(message)

data class SabrRoundTripResult(
    val mediaBytesReceived: Long,
    val redirectUrl: String? = null,
    val reloadToken: String? = null,
    val reloadRequested: Boolean = false,
    val backoffTimeMs: Int = 0,
    val endOfTrack: Boolean = false,
    val truncated: Boolean = false,
    val spsStatus: Int = StreamProtectionStatus.STATUS_UNKNOWN,
)

data class SabrSessionStats(
    val requests: Int,
    val redirects: Int,
    val reloads: Int,
    val totalBackoffMs: Long,
    val lastSpsStatus: Int,
    val droppedSsapParts: Int,
)

interface SabrSegmentSink {
    fun onFormatInitialized(metadata: FormatInitializationMetadata) {}
    fun onInitSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray)
    fun onMediaSegment(header: SabrMediaHeader, formatId: SabrFormatId, bytes: ByteArray)
    fun onEndOfTrack(formatId: SabrFormatId?) {}
    fun onSabrSeek(seek: SabrSeek) {}
}

interface SabrSessionCallbacks {
    fun onReloadPlayerResponse(reloadToken: String?): EngineStreamManifest? = null

    fun onMintPoToken(visitorData: String?): ByteArray? = null

    fun isNetworkAllowed(): Boolean = true

    fun onStatsUpdated(stats: SabrSessionStats) {}
}

class SabrSessionCoordinator(
    initialManifest: EngineStreamManifest,
    private val clientProfile: InnerTubeClientProfile,
    val segmentCache: SabrSegmentCache,
    private val callbacks: SabrSessionCallbacks = object : SabrSessionCallbacks {},
    private val clockMs: () -> Long = System::currentTimeMillis,
) {
    @Volatile var manifest: EngineStreamManifest = initialManifest
        private set

    @Volatile var currentStreamingUrl: String = initialManifest.serverAbrStreamingUrl.orEmpty()
        private set

    private val stateLock = Any()
    private val seekEpoch = AtomicLong(0L)

    private var ustreamerConfigBytes: ByteArray? = decodeUstreamerConfig(initialManifest.videoPlaybackUstreamerConfig)

    @Volatile private var playbackCookie: ByteArray? = null
    private var requestNumber: Int = 0
    @Volatile private var bandwidthEstimateBytesPerSec: Long = 20_000_000L
    @Volatile private var backoffUntilMs: Long = 0L
    @Volatile var lastPlayerTimeMs: Long = 0L
        private set

    private val sabrContextUpdates = LinkedHashMap<Int, SabrContextUpdate>()
    private val activeSabrContextTypes = LinkedHashSet<Int>()
    private val initializedFormatKeys = LinkedHashSet<String>()
    private val activeInitHashByFormat = ConcurrentHashMap<String, Int>()
    private val endSegmentNumByFormat = ConcurrentHashMap<String, Long>()
    @Volatile private var videoItags: Set<Int> = initialManifest.videoStreams.mapTo(HashSet()) { it.itag }
    @Volatile private var audioItags: Set<Int> = initialManifest.audioStreams.mapTo(HashSet()) { it.itag }

    private var consecutiveRedirects = 0
    private var consecutiveZeroMediaResponses = 0
    private var consecutiveAttestationPendingResponses = 0
    private var poTokenBytes: ByteArray? = null
    private var poTokenVisitorData: String? = null
    private var poTokenGenerationId = 0
    private var spsRejectCount = 0
    @Volatile private var lastSpsStatus = StreamProtectionStatus.STATUS_UNKNOWN
    private var lastManualFormatChangeMs: Long = 0L
    private var lastManualResolution: Int? = null
    private var lastManualDirection: Int? = null
    @Volatile private var lastSeekWallMs: Long = clockMs()

    private val totalRequests = AtomicInteger(0)
    private val totalRedirects = AtomicInteger(0)
    private val totalReloads = AtomicInteger(0)
    private var totalBackoffMs: Long = 0L
    private val droppedSsapParts = AtomicInteger(0)

    @Volatile var videoEndOfTrackReached: Boolean = false
        private set
    @Volatile var audioEndOfTrackReached: Boolean = false
        private set

    fun stats(): SabrSessionStats = SabrSessionStats(
        requests = totalRequests.get(),
        redirects = totalRedirects.get(),
        reloads = totalReloads.get(),
        totalBackoffMs = totalBackoffMs,
        lastSpsStatus = lastSpsStatus,
        droppedSsapParts = droppedSsapParts.get(),
    )

    fun isNetworkAllowed(): Boolean = callbacks.isNetworkAllowed()

    fun isUrlExpiringSoon(nowMs: Long = clockMs()): Boolean {
        val expireSec = YouTubeUrlRewriter.extractExpireEpochSeconds(currentStreamingUrl) ?: return false
        return (expireSec * 1_000L) - nowMs <= EXPIRY_PROACTIVE_RELOAD_MARGIN_MS
    }

    fun reloadIfExpiringSoon(nowMs: Long = clockMs()): Boolean {
        if (!isUrlExpiringSoon(nowMs)) return false
        totalReloads.incrementAndGet()
        val updated = callbacks.onReloadPlayerResponse(null)
        if (updated != null) {
            applyReloadedManifest(updated)
            callbacks.onStatsUpdated(stats())
            return true
        }
        callbacks.onStatsUpdated(stats())
        return false
    }

    fun isVideoFormat(formatId: SabrFormatId): Boolean? = when {
        formatId.itag in videoItags -> true
        formatId.itag in audioItags -> false
        else -> null
    }

    fun currentSeekEpoch(): Long = seekEpoch.get()

    fun remainingBackoffMs(nowMs: Long = clockMs()): Long =
        (backoffUntilMs - nowMs).coerceAtLeast(0L)

    fun clearBackoffForSeekOrSwitch() {
        synchronized(stateLock) {
            seekEpoch.incrementAndGet()
            backoffUntilMs = 0L
            videoEndOfTrackReached = false
            audioEndOfTrackReached = false
            lastSeekWallMs = clockMs()
        }
    }

    fun resetForReplay() {
        synchronized(stateLock) {
            seekEpoch.incrementAndGet()
            videoEndOfTrackReached = false
            audioEndOfTrackReached = false
            consecutiveZeroMediaResponses = 0
            consecutiveAttestationPendingResponses = 0
            consecutiveRedirects = 0
            backoffUntilMs = 0L
            lastSeekWallMs = clockMs()
            lastPlayerTimeMs = 0L
        }
    }

    fun onManualQualitySelected(height: Int, previousHeight: Int?) {
        lastManualResolution = height
        lastManualFormatChangeMs = clockMs()
        lastManualDirection = when {
            previousHeight == null -> 0
            height > previousHeight -> 1
            height < previousHeight -> -1
            else -> 0
        }
        backoffUntilMs = 0L
    }

    fun setPoToken(token: ByteArray?, visitorData: String?) {
        poTokenBytes = token
        poTokenVisitorData = visitorData
        poTokenGenerationId++
        spsRejectCount = 0
    }

    fun updateBandwidthEstimate(bytesPerSec: Long) {
        if (bytesPerSec > 0L) {
            bandwidthEstimateBytesPerSec = bytesPerSec
        }
    }

    fun nextRequestUrl(): String {
        val rn = requestNumber++
        val base = currentStreamingUrl
        val sep = if ('?' in base) '&' else '?'
        return "${base}${sep}rn=$rn"
    }

    fun buildRequestBytes(
        playerTimeMs: Long,
        selectedVideo: EngineStreamFormat?,
        selectedAudio: EngineStreamFormat?,
        isPrefetch: Boolean = false,
        audioOnly: Boolean = false,
    ): ByteArray {
        val now = clockMs()
        val clampedPlayerTimeMs = playerTimeMs.coerceAtLeast(0L)
        lastPlayerTimeMs = clampedPlayerTimeMs
        val videoFmtId = if (audioOnly) null else selectedVideo?.let(::toFormatId)
        val audioFmtId = selectedAudio?.let(::toFormatId)

        val caps = MediaCapabilitiesBuilder.build(
            videoFormat = if (audioOnly) null else selectedVideo,
            audioFormat = selectedAudio,
            allowHdr = false,
            allowSurround = false,
        )

        val abrState = SabrClientAbrState(
            timeSinceLastManualFormatSelectionMs = lastManualFormatChangeMs.takeIf { it > 0L }?.let { (now - it).coerceAtLeast(0L) },
            lastManualDirection = lastManualDirection,
            lastManualSelectedResolution = lastManualResolution,
            stickyResolution = selectedVideo?.height,
            clientViewportIsFlexible = false,
            bandwidthEstimateBytesPerSec = bandwidthEstimateBytesPerSec,
            playerTimeMs = clampedPlayerTimeMs,
            timeSinceLastSeekMs = (now - lastSeekWallMs).coerceAtLeast(0L),
            visibility = 2,
            elapsedWallTimeMs = 1_000L,
            mediaCapabilities = caps,
            timeSinceLastActionMs = 1_000L,
            enabledTrackTypesBitfield = if (audioOnly) {
                SabrClientAbrState.TRACK_TYPE_AUDIO_ONLY
            } else {
                SabrClientAbrState.TRACK_TYPE_VIDEO_AND_AUDIO
            },
            drcEnabled = false,
            isPrefetch = isPrefetch,
            audioTrackId = selectedAudio?.audioTrack?.id,
            enableSabrHostFallback = true,
            supportsChangeType = false,
        )

        val activeContexts = ArrayList<SabrContextData>()
        val unsentContexts = ArrayList<Int>()
        val currentCookie: ByteArray?
        val initIds = ArrayList<SabrFormatId>(2)
        val selectedVideoIds = listOfNotNull(videoFmtId)
        val selectedAudioIds = listOfNotNull(audioFmtId)
        synchronized(stateLock) {
            for ((type, update) in sabrContextUpdates) {
                if (type in activeSabrContextTypes) {
                    activeContexts.add(SabrContextData(type = type, value = update.value))
                } else {
                    unsentContexts.add(type)
                }
            }
            currentCookie = playbackCookie
            for (fmtId in selectedVideoIds + selectedAudioIds) {
                if (fmtId.key in initializedFormatKeys) {
                    initIds.add(fmtId)
                }
            }
        }

        val validPoToken = if (
            clientProfile.supportsWebPoToken &&
            poTokenBytes != null &&
            poTokenVisitorData == manifest.visitorDataUsed
        ) {
            poTokenBytes
        } else {
            null
        }

        val clientInfo = SabrClientInfo(
            hl = clientProfile.hl,
            deviceMake = clientProfile.deviceMake.ifBlank { null },
            deviceModel = clientProfile.deviceModel.ifBlank { null },
            clientName = clientProfile.clientHeaderId.toIntOrNull() ?: 101,
            clientVersion = clientProfile.clientVersion,
            osName = clientProfile.osName.ifBlank { null },
            osVersion = clientProfile.osVersion.ifBlank { null },
        )

        val req = VideoPlaybackAbrRequest(
            clientAbrState = abrState,
            initializationFormatIds = initIds,
            bufferedRanges = segmentCache.buildBufferedRanges(),
            videoPlaybackUstreamerConfig = ustreamerConfigBytes,
            selectedAudioFormatIds = selectedAudioIds,
            selectedVideoFormatIds = selectedVideoIds,
            streamerContext = SabrStreamerContext(
                clientInfo = clientInfo,
                poToken = validPoToken,
                playbackCookie = currentCookie,
                sabrContexts = activeContexts,
                unsentSabrContexts = unsentContexts,
            ),
        )
        totalRequests.incrementAndGet()
        return SabrProtoCodec.encodeVideoPlaybackAbrRequest(req)
    }

    fun processUmpResponse(
        bytes: ByteArray,
        sink: SabrSegmentSink,
        shouldCancel: () -> Boolean = { false },
        requestEpoch: Long = seekEpoch.get(),
    ): SabrRoundTripResult {
        return processUmpStream(
            input = ByteArrayInputStream(bytes),
            sink = sink,
            shouldCancel = shouldCancel,
            requestEpoch = requestEpoch,
        )
    }

    fun processUmpStream(
        input: InputStream,
        sink: SabrSegmentSink,
        shouldCancel: () -> Boolean = { false },
        requestEpoch: Long = seekEpoch.get(),
    ): SabrRoundTripResult {
        val generationAtStart = poTokenGenerationId
        val headersById = HashMap<Int, SabrMediaHeader>()
        val buffersById = HashMap<Int, ByteArrayOutputStream>()
        val skippedHeaderIds = HashSet<Int>()

        var mediaBytes = 0L
        var redirectUrl: String? = null
        var reloadToken: String? = null
        var reloadRequested = false
        var backoffMs = 0
        var sawEndOfTrack = false
        var spsStatus = StreamProtectionStatus.STATUS_UNKNOWN
        var sabrError: SabrError? = null

        val parser = UmpStreamParser(
            listener = object : UmpPartListener {
                override fun onPart(partType: Int, data: ByteArray, offset: Int, length: Int) {
                    if (shouldCancel()) return
                    when (partType) {
                        UmpPartId.FORMAT_INITIALIZATION_METADATA -> {
                            val meta = SabrProtoCodec.decodeFormatInitializationMetadata(data, offset, length)
                            if (meta.videoId != null && meta.videoId != manifest.videoId) {
                                droppedSsapParts.incrementAndGet()
                                return
                            }
                            meta.formatId?.let { fmtId ->
                                initializedFormatKeys.add(fmtId.key)
                                if (meta.endSegmentNum > 0L) {
                                    endSegmentNumByFormat[fmtId.key] = meta.endSegmentNum
                                }
                            }
                            sink.onFormatInitialized(meta)
                        }

                        UmpPartId.MEDIA_HEADER -> {
                            val header = SabrProtoCodec.decodeMediaHeader(data, offset, length)
                            if (header.videoId != null && header.videoId != manifest.videoId) {
                                skippedHeaderIds.add(header.headerId)
                                droppedSsapParts.incrementAndGet()
                                return
                            }
                            headersById[header.headerId] = header
                            buffersById[header.headerId] = ByteArrayOutputStream()
                        }

                        UmpPartId.MEDIA_END -> {
                            val idResult = UmpStreamParser.readVarInt(data, offset, offset + length) ?: return
                            val headerId = idResult.value.toInt()
                            if (skippedHeaderIds.remove(headerId)) return
                            val header = headersById.remove(headerId) ?: return
                            val raw = buffersById.remove(headerId)?.toByteArray() ?: return
                            if (raw.isEmpty()) return

                            val payload = decompressIfNeeded(header, raw) ?: return
                            val fmtId = header.resolvedFormatId()
                            initializedFormatKeys.add(fmtId.key)

                            if (header.isInitializationSegment) {
                                val hash = payload.contentHashCode()
                                val prevHash = activeInitHashByFormat[fmtId.key]
                                if (prevHash != hash || segmentCache.getInitSegment(fmtId) == null) {
                                    activeInitHashByFormat[fmtId.key] = hash
                                    segmentCache.putInitSegment(fmtId, payload)
                                    sink.onInitSegment(header, fmtId, payload)
                                }
                            } else {
                                segmentCache.putSegment(
                                    CachedSabrSegment(
                                        formatId = fmtId,
                                        segmentNum = header.segmentNum,
                                        startMs = header.resolvedStartMs(),
                                        durationMs = header.resolvedDurationMs(),
                                        timeRange = header.timeRange,
                                        bytes = payload,
                                    ),
                                )
                                sink.onMediaSegment(header, fmtId, payload)
                                val endSeg = endSegmentNumByFormat[fmtId.key]
                                if (endSeg != null && endSeg > 0L && header.segmentNum.toLong() >= endSeg) {
                                    if (requestEpoch == seekEpoch.get()) {
                                        markTrackEndOfTrack(fmtId)
                                        sawEndOfTrack = true
                                    }
                                }
                            }
                        }

                        UmpPartId.NEXT_REQUEST_POLICY -> {
                            val policy: NextRequestPolicy = SabrProtoCodec.decodeNextRequestPolicy(data, offset, length)
                            synchronized(stateLock) {
                                if (policy.playbackCookie != null && policy.playbackCookie.isNotEmpty()) {
                                    playbackCookie = policy.playbackCookie
                                }
                                if (policy.backoffTimeMs > 0 && requestEpoch == seekEpoch.get()) {
                                    backoffMs = policy.backoffTimeMs
                                    backoffUntilMs = clockMs() + backoffMs
                                    totalBackoffMs += backoffMs
                                }
                            }
                        }

                        UmpPartId.SABR_REDIRECT -> {
                            val redirect: SabrRedirect = SabrProtoCodec.decodeSabrRedirect(data, offset, length)
                            if (!redirect.url.isNullOrBlank()) {
                                redirectUrl = redirect.url
                            }
                        }

                        UmpPartId.SABR_ERROR -> {
                            sabrError = SabrProtoCodec.decodeSabrError(data, offset, length)
                        }

                        UmpPartId.SABR_SEEK -> {
                            val seek = SabrProtoCodec.decodeSabrSeek(data, offset, length)
                            sink.onSabrSeek(seek)
                        }

                        UmpPartId.RELOAD_PLAYER_RESPONSE -> {
                            reloadRequested = true
                            val ctx = SabrProtoCodec.decodeReloadPlaybackContext(data, offset, length)
                            reloadToken = ctx.reloadToken
                        }

                        UmpPartId.SABR_CONTEXT_UPDATE -> {
                            val update = SabrProtoCodec.decodeSabrContextUpdate(data, offset, length)
                            applyContextUpdate(update)
                        }

                        UmpPartId.SABR_CONTEXT_SENDING_POLICY -> {
                            val policy = SabrProtoCodec.decodeSabrContextSendingPolicy(data, offset, length)
                            applyContextSendingPolicy(policy)
                        }

                        UmpPartId.STREAM_PROTECTION_STATUS -> {
                            val sps = SabrProtoCodec.decodeStreamProtectionStatus(data, offset, length)
                            spsStatus = sps.status
                            lastSpsStatus = sps.status
                            handleStreamProtectionStatus(sps, generationAtStart)
                        }

                        UmpPartId.END_OF_TRACK -> {
                            if (requestEpoch != seekEpoch.get()) return
                            sawEndOfTrack = true
                            val eotFormatId = SabrProtoCodec.decodeEndOfTrackFormatId(data, offset, length)
                            if (eotFormatId != null) {
                                markTrackEndOfTrack(eotFormatId)
                                sink.onEndOfTrack(eotFormatId)
                            } else {
                                synchronized(stateLock) {
                                    videoEndOfTrackReached = true
                                    audioEndOfTrackReached = true
                                }
                                sink.onEndOfTrack(null)
                            }
                        }
                    }
                }

                override fun onPartialPart(
                    partType: Int,
                    chunk: ByteArray,
                    chunkOffset: Int,
                    chunkLength: Int,
                    partOffset: Long,
                    totalSize: Long,
                ): Boolean {
                    if (partType != UmpPartId.MEDIA) return false
                    if (shouldCancel()) return true
                    if (partOffset == 0L) {
                        val idRes = UmpStreamParser.readVarInt(chunk, chunkOffset, chunkOffset + chunkLength)
                            ?: return false
                        val headerId = idRes.value.toInt()
                        activeStreamHeaderId = headerId
                        if (headerId in skippedHeaderIds) {
                            return true
                        }
                        val out = buffersById[headerId] ?: return true
                        val payloadStart = idRes.nextOffset
                        val payloadLen = (chunkOffset + chunkLength) - payloadStart
                        if (payloadLen > 0) {
                            out.write(chunk, payloadStart, payloadLen)
                            mediaBytes += payloadLen
                        }
                        return true
                    } else {
                        val headerId = activeStreamHeaderId
                        if (headerId in skippedHeaderIds) return true
                        val out = buffersById[headerId] ?: return true
                        out.write(chunk, chunkOffset, chunkLength)
                        mediaBytes += chunkLength
                        return true
                    }
                }

                private var activeStreamHeaderId: Int = -1
            },
        )

        val cleanEof = UmpStreamParser.parseStream(
            input = input,
            parser = parser,
            shouldCancel = shouldCancel,
        )

        buffersById.clear()
        headersById.clear()

        sabrError?.let { err ->
            throw SabrFatalErrorException(err.type, err.code)
        }

        if (redirectUrl != null) {
            consecutiveRedirects++
            totalRedirects.incrementAndGet()
            if (consecutiveRedirects > MAX_CONSECUTIVE_REDIRECTS) {
                throw SabrRedirectLoopException("Exceeded $MAX_CONSECUTIVE_REDIRECTS consecutive SABR redirects")
            }
            currentStreamingUrl = stripRnQueryParam(redirectUrl!!)
            if (requestEpoch == seekEpoch.get()) {
                backoffUntilMs = 0L
            }
        } else {
            consecutiveRedirects = 0
        }

        if (reloadRequested) {
            totalReloads.incrementAndGet()
            applyReloadedManifest(callbacks.onReloadPlayerResponse(reloadToken))
        }

        if (mediaBytes > 0L) {
            consecutiveZeroMediaResponses = 0
            consecutiveAttestationPendingResponses = 0
        } else if (spsStatus == StreamProtectionStatus.STATUS_ATTESTATION_PENDING) {
            consecutiveAttestationPendingResponses++
            if (consecutiveAttestationPendingResponses >= MAX_CONSECUTIVE_ATTESTATION_PENDING) {
                throw SabrSoftBlockedException(
                    "Client ${clientProfile.clientName} returned $consecutiveAttestationPendingResponses consecutive " +
                        "0-byte ATTESTATION_PENDING responses (backoff=${backoffMs}ms)",
                )
            }
        } else {
            val isBenignEmpty = sawEndOfTrack || redirectUrl != null || reloadRequested
            if (!isBenignEmpty) {
                consecutiveZeroMediaResponses++
                if (consecutiveZeroMediaResponses >= MAX_CONSECUTIVE_ZERO_MEDIA_RESPONSES) {
                    throw SabrSoftBlockedException(
                        "Client ${clientProfile.clientName} returned $consecutiveZeroMediaResponses consecutive " +
                            "0-byte SABR responses (backoff=${backoffMs}ms, sps=$spsStatus)",
                    )
                }
            }
        }

        callbacks.onStatsUpdated(stats())

        return SabrRoundTripResult(
            mediaBytesReceived = mediaBytes,
            redirectUrl = redirectUrl,
            reloadToken = reloadToken,
            reloadRequested = reloadRequested,
            backoffTimeMs = backoffMs,
            endOfTrack = sawEndOfTrack,
            truncated = !cleanEof,
            spsStatus = spsStatus,
        )
    }

    fun applyReloadedManifest(updated: EngineStreamManifest?): Boolean {
        if (updated == null) return false
        val newUrl = updated.serverAbrStreamingUrl?.takeIf { it.isNotBlank() }
            ?: throw SabrFatalErrorException("sabr.reload_missing_url", 0)
        synchronized(stateLock) {
            manifest = updated
            videoItags = updated.videoStreams.mapTo(HashSet()) { it.itag }
            audioItags = updated.audioStreams.mapTo(HashSet()) { it.itag }
            currentStreamingUrl = stripRnQueryParam(newUrl)
            ustreamerConfigBytes = decodeUstreamerConfig(updated.videoPlaybackUstreamerConfig)
            sabrContextUpdates.clear()
            activeSabrContextTypes.clear()
            playbackCookie = null
            consecutiveZeroMediaResponses = 0
            consecutiveAttestationPendingResponses = 0
            consecutiveRedirects = 0
        }
        return true
    }

    private fun markTrackEndOfTrack(formatId: SabrFormatId) {
        synchronized(stateLock) {
            when (isVideoFormat(formatId)) {
                true -> videoEndOfTrackReached = true
                false -> audioEndOfTrackReached = true
                null -> {
                    videoEndOfTrackReached = true
                    audioEndOfTrackReached = true
                }
            }
        }
    }

    private fun applyContextUpdate(update: SabrContextUpdate) {
        if (update.type == 0) return
        synchronized(stateLock) {
            if (update.writePolicy == SabrContextUpdate.WRITE_POLICY_KEEP_EXISTING &&
                sabrContextUpdates.containsKey(update.type)
            ) {
                return
            }
            sabrContextUpdates[update.type] = update
            if (update.sendByDefault) {
                activeSabrContextTypes.add(update.type)
            }
        }
    }

    private fun applyContextSendingPolicy(policy: SabrContextSendingPolicy) {
        synchronized(stateLock) {
            for (type in policy.startPolicy) {
                if (sabrContextUpdates.containsKey(type)) activeSabrContextTypes.add(type)
            }
            for (type in policy.stopPolicy) {
                activeSabrContextTypes.remove(type)
            }
            for (type in policy.discardPolicy) {
                activeSabrContextTypes.remove(type)
                sabrContextUpdates.remove(type)
            }
        }
    }

    private fun handleStreamProtectionStatus(sps: StreamProtectionStatus, generationAtStart: Int) {
        if (generationAtStart != poTokenGenerationId) return
        when (sps.status) {
            StreamProtectionStatus.STATUS_OK -> {
                spsRejectCount = 0
            }
            StreamProtectionStatus.STATUS_ATTESTATION_PENDING -> {
                if (clientProfile.supportsWebPoToken) {
                    val minted = callbacks.onMintPoToken(manifest.visitorDataUsed)
                    if (minted != null && minted.isNotEmpty()) {
                        setPoToken(minted, manifest.visitorDataUsed)
                    }
                }
            }
            StreamProtectionStatus.STATUS_ATTESTATION_REJECTED -> {
                spsRejectCount++
                val maxAllowed = minOf(if (sps.maxRetries > 0) sps.maxRetries else 3, 3)
                if (spsRejectCount >= maxAllowed) {
                    throw SabrFatalErrorException("sabr.sps_rejected", sps.status)
                }
                if (clientProfile.supportsWebPoToken) {
                    val minted = callbacks.onMintPoToken(manifest.visitorDataUsed)
                    if (minted != null && minted.isNotEmpty()) {
                        poTokenBytes = minted
                        poTokenVisitorData = manifest.visitorDataUsed
                        poTokenGenerationId++
                    }
                }
            }
        }
    }

    private fun decompressIfNeeded(header: SabrMediaHeader, raw: ByteArray): ByteArray? {
        return when (header.compressionType) {
            SabrMediaHeader.COMPRESSION_NONE -> raw
            SabrMediaHeader.COMPRESSION_GZIP -> try {
                GZIPInputStream(ByteArrayInputStream(raw)).use { gz ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    var total = 0L
                    while (true) {
                        val n = gz.read(buf)
                        if (n < 0) break
                        total += n
                        if (total > MAX_DECOMPRESSED_SEGMENT_BYTES) {
                            throw IOException(
                                "SABR gzip segment exceeded max decompressed size of $MAX_DECOMPRESSED_SEGMENT_BYTES bytes",
                            )
                        }
                        out.write(buf, 0, n)
                    }
                    out.toByteArray()
                }
            } catch (_: java.util.zip.ZipException) {
                null
            } catch (_: java.io.EOFException) {
                null
            }
            else -> null
        }
    }

    companion object {
        const val MAX_CONSECUTIVE_REDIRECTS = 3
        const val MAX_CONSECUTIVE_ZERO_MEDIA_RESPONSES = 2
        const val MAX_CONSECUTIVE_ATTESTATION_PENDING = 3
        const val MAX_DECOMPRESSED_SEGMENT_BYTES = 32L * 1024L * 1024L
        const val EXPIRY_PROACTIVE_RELOAD_MARGIN_MS = 60_000L

        internal fun stripRnQueryParam(url: String): String {
            val hashIdx = url.indexOf('#')
            val fragment = if (hashIdx >= 0) url.substring(hashIdx) else ""
            val withoutHash = if (hashIdx >= 0) url.substring(0, hashIdx) else url
            val qIdx = withoutHash.indexOf('?')
            if (qIdx < 0) return url
            val base = withoutHash.substring(0, qIdx)
            val query = withoutHash.substring(qIdx + 1)
            val kept = query.split('&').filter { param ->
                param.isNotEmpty() && !param.startsWith("rn=", ignoreCase = true)
            }
            return if (kept.isEmpty()) {
                base + fragment
            } else {
                base + "?" + kept.joinToString("&") + fragment
            }
        }

        fun toFormatId(format: EngineStreamFormat): SabrFormatId {
            return SabrFormatId(
                itag = format.itag,
                lastModified = format.lastModifiedUs ?: 0L,
                xtags = format.xtags,
            )
        }

        private fun decodeUstreamerConfig(b64: String?): ByteArray? {
            if (b64.isNullOrBlank()) return null
            return BotGuardChallengeParser.decodeBase64Flexible(b64)
        }
    }
}
