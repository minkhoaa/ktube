package com.ktuber.mediaengine.dash

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import com.ktuber.mediaengine.extractor.EngineStreamFormat
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Hardware capability profile discovered once on a background thread.
 */
data class HardwareCodecProfile(
    val hwAv1: Boolean,
    val hwAv1LowLatency: Boolean,
    val hwVp9: Boolean,
    val hwVp9LowLatency: Boolean,
    val hwAvc: Boolean,
    val hwAvcLowLatency: Boolean,
    val warmupDurationMs: Long = 0L,
    val hwVp9Profile2: Boolean = false,
    val hwAv1Main10: Boolean = false,
    val hwHevcMain10: Boolean = false,
    val hwHevc: Boolean = false,
    val displaySupportsHdr: Boolean = true,
)

enum class VideoCodecFamily {
    AV1,
    VP9,
    HEVC,
    AVC,
    OTHER,
}

data class CodecCapabilityInfo(
    val mimeType: String,
    val name: String,
    val isEncoder: Boolean,
    val isHardwareAccelerated: Boolean,
    val isLowLatency: Boolean,
    val supportsTenBitHdr: Boolean = false,
)

/**
 * Abstraction over Android [MediaCodecList] so device profiles can be deterministically
 * tested in JVM unit tests without physical hardware.
 */
fun interface CodecProbe {
    fun listDecoders(): List<CodecCapabilityInfo>
}

class AndroidMediaCodecProbe : CodecProbe {
    override fun listDecoders(): List<CodecCapabilityInfo> {
        val result = mutableListOf<CodecCapabilityInfo>()
        val infos = runCatching {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        }.getOrElse { emptyArray() }

        for (info in infos) {
            if (info.isEncoder) continue
            val name = info.name ?: continue
            // Skip DRM-only secure decoders which cannot decode clear YouTube streams.
            if (name.endsWith(".secure", ignoreCase = true)) continue
            val isHw = isHardwareDecoder(info, name)
            for (type in info.supportedTypes) {
                val lowLatency = isLowLatencyDecoder(info, name, type)
                val tenBitHdr = if (isHw) supportsTenBitHdrProfile(info, type) else false
                result.add(
                    CodecCapabilityInfo(
                        mimeType = type.lowercase(),
                        name = name,
                        isEncoder = false,
                        isHardwareAccelerated = isHw,
                        isLowLatency = lowLatency,
                        supportsTenBitHdr = tenBitHdr,
                    ),
                )
            }
        }
        return result
    }

    private fun isHardwareDecoder(info: MediaCodecInfo, name: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return info.isHardwareAccelerated && !info.isSoftwareOnly
        }
        val lower = name.lowercase()
        return !lower.startsWith("omx.google.") &&
            !lower.startsWith("c2.android.") &&
            !lower.contains(".sw.") &&
            !lower.contains("ffmpeg")
    }

    private fun isLowLatencyDecoder(info: MediaCodecInfo, name: String, mimeType: String): Boolean {
        if (name.contains("low_latency", ignoreCase = true) ||
            name.contains("lowlatency", ignoreCase = true)
        ) {
            return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return runCatching {
                info.getCapabilitiesForType(mimeType)
                    .isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency)
            }.getOrDefault(false)
        }
        return false
    }

    private fun supportsTenBitHdrProfile(info: MediaCodecInfo, mimeType: String): Boolean {
        val levels = runCatching {
            info.getCapabilitiesForType(mimeType).profileLevels
        }.getOrNull() ?: return false
        return when (mimeType.lowercase()) {
            MimeTypes.VIDEO_VP9 -> levels.any { pl ->
                pl.profile == MediaCodecInfo.CodecProfileLevel.VP9Profile2 ||
                    pl.profile == MediaCodecInfo.CodecProfileLevel.VP9Profile2HDR ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                        pl.profile == MediaCodecInfo.CodecProfileLevel.VP9Profile2HDR10Plus)
            }
            MimeTypes.VIDEO_AV1 -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    false
                } else {
                    levels.any { pl ->
                        pl.profile == MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10 ||
                            pl.profile == MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10 ||
                            pl.profile == MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10Plus
                    }
                }
            }
            MimeTypes.VIDEO_H265 -> levels.any { pl ->
                pl.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10 ||
                    pl.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10 ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                        pl.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10Plus)
            }
            else -> false
        }
    }
}

/**
 * Probes device hardware video decoders (AV1, VP9, AVC) + low-latency features once on a
 * background thread, warms Media3's [MediaCodecUtil] cache (mirroring PureTuber's
 * PlayerDirector warm-codec-cache), and provides codec ranking per target resolution:
 * - 720p-1080p: VP9 preferred (283-471 KB Seg 0) or HW AV1 (298-498 KB Seg 0)
 * - 4K (2160p / >=1440p): HW AV1 preferred (2.71 MB vs VP9 5.24 MB Seg 0)
 * - H.264 (AVC) fallback only when device lacks HW decode for VP9/AV1 or no VP9/AV1 stream exists.
 */
class HardwareCodecSelector(
    private val probe: CodecProbe = AndroidMediaCodecProbe(),
    private val warmMedia3Cache: Boolean = true,
    private val displayHdrSupported: (() -> Boolean)? = null,
) {
    @Volatile
    private var cachedProfile: HardwareCodecProfile? = null
    private val warmupStarted = AtomicBoolean(false)
    private val lock = Any()

    /**
     * Launches a single low-priority background thread to probe hardware decoders and
     * pre-populate Media3's [MediaCodecUtil] decoder cache before the user taps a video.
     */
    fun warmUpAsync() {
        if (!warmupStarted.compareAndSet(false, true)) return
        val thread = Thread(
            {
                runCatching {
                    val profile = getProfile()
                    if (warmMedia3Cache) {
                        warmMedia3DecoderCache()
                    }
                    Log.i(
                        TAG,
                        "Codec warmup done in ${profile.warmupDurationMs}ms: " +
                            "hwAv1=${profile.hwAv1}(ll=${profile.hwAv1LowLatency}), " +
                            "hwVp9=${profile.hwVp9}(ll=${profile.hwVp9LowLatency}), " +
                            "hwAvc=${profile.hwAvc}(ll=${profile.hwAvcLowLatency})",
                    )
                }.onFailure { err ->
                    Log.w(TAG, "Codec warmup failed: ${err.message}")
                }
            },
            "ktuber-warm-codec-cache",
        )
        thread.isDaemon = true
        thread.priority = Thread.NORM_PRIORITY
        thread.start()
    }

    /**
     * Non-blocking snapshot of the hardware decoder profile safe for the Android Main Thread.
     * Returns the probed profile if warm-up has already completed, or a conservative fallback
     * without ever contending on [lock] or running `MediaCodecList` on the UI thread.
     */
    fun getCachedProfileOrFallback(): HardwareCodecProfile {
        return cachedProfile ?: FALLBACK_PROFILE
    }

    /**
     * Returns the cached hardware decoder profile, computing it synchronously once if warm-up
     * has not completed yet.
     */
    fun getProfile(): HardwareCodecProfile {
        cachedProfile?.let { return it }
        synchronized(lock) {
            cachedProfile?.let { return it }
            val startMs = safeElapsedRealtime()
            val decoders = runCatching { probe.listDecoders() }.getOrElse { emptyList() }
            var hwAv1 = false
            var hwAv1Ll = false
            var hwAv1Main10 = false
            var hwVp9 = false
            var hwVp9Ll = false
            var hwVp9Profile2 = false
            var hwAvc = false
            var hwAvcLl = false
            var hwHevc = false
            var hwHevcMain10 = false

            for (decoder in decoders) {
                if (decoder.isEncoder || !decoder.isHardwareAccelerated) continue
                when (decoder.mimeType.lowercase()) {
                    MimeTypes.VIDEO_AV1 -> {
                        hwAv1 = true
                        if (decoder.isLowLatency) hwAv1Ll = true
                        if (decoder.supportsTenBitHdr) hwAv1Main10 = true
                    }
                    MimeTypes.VIDEO_VP9 -> {
                        hwVp9 = true
                        if (decoder.isLowLatency) hwVp9Ll = true
                        if (decoder.supportsTenBitHdr) hwVp9Profile2 = true
                    }
                    MimeTypes.VIDEO_H264 -> {
                        hwAvc = true
                        if (decoder.isLowLatency) hwAvcLl = true
                    }
                    MimeTypes.VIDEO_H265 -> {
                        hwHevc = true
                        if (decoder.supportsTenBitHdr) hwHevcMain10 = true
                    }
                }
            }

            val displaySupportsHdr = displayHdrSupported?.let { probeHdr ->
                runCatching { probeHdr() }.getOrDefault(false)
            } ?: true

            val elapsed = (safeElapsedRealtime() - startMs).coerceAtLeast(0L)
            val profile = HardwareCodecProfile(
                hwAv1 = hwAv1,
                hwAv1LowLatency = hwAv1Ll,
                hwVp9 = hwVp9,
                hwVp9LowLatency = hwVp9Ll,
                hwAvc = hwAvc,
                hwAvcLowLatency = hwAvcLl,
                warmupDurationMs = elapsed,
                hwVp9Profile2 = hwVp9Profile2,
                hwAv1Main10 = hwAv1Main10,
                hwHevcMain10 = hwHevcMain10,
                hwHevc = hwHevc,
                displaySupportsHdr = displaySupportsHdr,
            )
            cachedProfile = profile
            return profile
        }
    }

    @OptIn(UnstableApi::class)
    private fun warmMedia3DecoderCache() {
        val mimes = listOf(MimeTypes.VIDEO_VP9, MimeTypes.VIDEO_AV1, MimeTypes.VIDEO_H264)
        for (mime in mimes) {
            runCatching {
                MediaCodecUtil.getDecoderInfos(mime, false, false)
            }
        }
    }

    /**
     * Returns ordered codec preference for a given target video height.
     * - 4K / QHD (>= 1440p): HW AV1 > HW VP9 > AVC
     * - 720p-1080p / Auto (0): HW VP9 > HW AV1 > AVC
     * - Fallback without HW VP9/AV1: AVC first.
     */
    fun preferredCodecOrderForHeight(
        targetHeight: Int,
        profile: HardwareCodecProfile = getProfile(),
    ): List<VideoCodecFamily> {
        val order = mutableListOf<VideoCodecFamily>()
        val isUltraHd = targetHeight >= ULTRA_HD_MIN_HEIGHT

        if (isUltraHd) {
            if (profile.hwAv1) order.add(VideoCodecFamily.AV1)
            if (profile.hwVp9) order.add(VideoCodecFamily.VP9)
            if (profile.hwHevc || profile.hwHevcMain10) order.add(VideoCodecFamily.HEVC)
            order.add(VideoCodecFamily.AVC)
        } else {
            if (profile.hwVp9) order.add(VideoCodecFamily.VP9)
            if (profile.hwAv1) order.add(VideoCodecFamily.AV1)
            if (profile.hwHevc || profile.hwHevcMain10) order.add(VideoCodecFamily.HEVC)
            order.add(VideoCodecFamily.AVC)
        }

        // Software fallback only at the very end if nothing else matches.
        if (VideoCodecFamily.VP9 !in order) order.add(VideoCodecFamily.VP9)
        if (VideoCodecFamily.AV1 !in order) order.add(VideoCodecFamily.AV1)
        if (VideoCodecFamily.HEVC !in order) order.add(VideoCodecFamily.HEVC)
        order.add(VideoCodecFamily.OTHER)
        return order
    }

    /**
     * Returns Media3 MIME types ordered for [androidx.media3.common.TrackSelectionParameters.Builder.setPreferredVideoMimeTypes].
     */
    fun preferredVideoMimeTypes(
        targetHeight: Int = 0,
        profile: HardwareCodecProfile = getProfile(),
    ): Array<String> {
        val mimes = mutableListOf<String>()
        for (family in preferredCodecOrderForHeight(targetHeight, profile)) {
            when (family) {
                VideoCodecFamily.AV1 -> if (profile.hwAv1) mimes.add(MimeTypes.VIDEO_AV1)
                VideoCodecFamily.VP9 -> if (profile.hwVp9 || !profile.hwAvc) mimes.add(MimeTypes.VIDEO_VP9)
                VideoCodecFamily.HEVC -> if (profile.hwHevc || profile.hwHevcMain10) mimes.add(MimeTypes.VIDEO_H265)
                VideoCodecFamily.AVC -> mimes.add(MimeTypes.VIDEO_H264)
                VideoCodecFamily.OTHER -> Unit
            }
        }
        if (mimes.isEmpty()) {
            mimes.add(MimeTypes.VIDEO_H264)
        }
        return mimes.distinct().toTypedArray()
    }

    /**
     * Returns Media3 MIME types ordered for [androidx.media3.common.TrackSelectionParameters.Builder.setPreferredVideoMimeTypes],
     * prioritizing MIME types that actually provide the highest available resolution at or below
     * [targetHeight] so Media3's `DefaultTrackSelector` never locks to a lower-resolution preferred
     * codec (e.g., 1080p AV1) when another HW codec (e.g., 2160p VP9) satisfies the requested quality.
     */
    fun preferredVideoMimeTypesForStreams(
        streams: List<EngineStreamFormat>,
        targetHeight: Int = 0,
        profile: HardwareCodecProfile = getProfile(),
    ): Array<String> {
        val valid = streams.filter { it.isVideo && it.url.isNotBlank() }
        if (targetHeight <= 0 || valid.isEmpty()) {
            return preferredVideoMimeTypes(targetHeight, profile)
        }

        val tiersAtOrBelow = valid.map(::effectiveResolutionTier).filter { it in 1..targetHeight }
        val targetTier = tiersAtOrBelow.maxOrNull()
            ?: valid.map(::effectiveResolutionTier).filter { it > 0 }.minOrNull()
            ?: return preferredVideoMimeTypes(targetHeight, profile)

        val baseOrder = preferredVideoMimeTypes(targetTier, profile).toList()
        val coveringMimes = valid
            .filter { effectiveResolutionTier(it) == targetTier }
            .map { familyToMimeType(classifyCodec(it.codecs, it.mimeType)) }
            .filterNotNull()
            .toSet()

        if (coveringMimes.isEmpty()) {
            return baseOrder.toTypedArray()
        }

        val prioritized = baseOrder.filter { it in coveringMimes } +
            baseOrder.filter { it !in coveringMimes }
        return prioritized.distinct().toTypedArray()
    }

    /**
     * Filters and ranks adaptive video streams for [InMemoryDashBuilder]:
     * - Drops software-decoded AV1 when device lacks HW AV1 (provided another codec exists).
     * - Drops software-decoded VP9 when device lacks HW VP9 (provided HW AVC/AV1 exists).
     * - When HW VP9 or HW AV1 streams cover a resolution, drops fat H.264 duplicates for that
     *   resolution so ABR never opens heavy H.264 Segment 0 (1.3 MB vs 471 KB VP9).
     * - Ranks remaining streams by codec priority for [targetHeight], then descending resolution/fps.
     */
    fun selectAndRankVideoStreams(
        streams: List<EngineStreamFormat>,
        targetHeight: Int = 0,
        profile: HardwareCodecProfile = getProfile(),
    ): List<EngineStreamFormat> {
        val valid = streams.filter { it.isVideo && it.url.isNotBlank() }
        if (valid.isEmpty()) return emptyList()

        val hasModernHwStreams = valid.any { stream ->
            when (classifyCodec(stream.codecs, stream.mimeType)) {
                VideoCodecFamily.AV1 -> profile.hwAv1
                VideoCodecFamily.VP9 -> profile.hwVp9
                else -> false
            }
        }

        val hasAnyNonAv1 = valid.any { classifyCodec(it.codecs, it.mimeType) != VideoCodecFamily.AV1 }
        val hasHwFallbackForVp9 = valid.any { stream ->
            val family = classifyCodec(stream.codecs, stream.mimeType)
            (family == VideoCodecFamily.AVC && profile.hwAvc) ||
                (family == VideoCodecFamily.AV1 && profile.hwAv1)
        }

        val hwModernTiers = valid
            .filter { stream ->
                when (classifyCodec(stream.codecs, stream.mimeType)) {
                    VideoCodecFamily.AV1 -> profile.hwAv1
                    VideoCodecFamily.VP9 -> profile.hwVp9
                    else -> false
                }
            }
            .map(::effectiveResolutionTier)
            .filter { it > 0 }
            .toSet()

        val filtered = valid.filter { stream ->
            when (classifyCodec(stream.codecs, stream.mimeType)) {
                VideoCodecFamily.AV1 -> profile.hwAv1 || !hasAnyNonAv1
                VideoCodecFamily.VP9 -> profile.hwVp9 || !hasHwFallbackForVp9
                VideoCodecFamily.HEVC -> profile.hwHevc || profile.hwHevcMain10 || !hasModernHwStreams
                VideoCodecFamily.AVC -> {
                    if (!hasModernHwStreams) {
                        true
                    } else {
                        // Keep AVC only for resolution tiers not covered by HW VP9/AV1.
                        val tier = effectiveResolutionTier(stream)
                        tier > 0 && tier !in hwModernTiers
                    }
                }
                VideoCodecFamily.OTHER -> !hasModernHwStreams
            }
        }.ifEmpty { valid }

        val codecRank = preferredCodecOrderForHeight(targetHeight, profile)
            .withIndex()
            .associate { (index, family) -> family to index }

        return filtered.sortedWith(
            compareBy<EngineStreamFormat> { stream ->
                val tierForRanking = if (targetHeight > 0) targetHeight else effectiveResolutionTier(stream)
                val family = classifyCodec(stream.codecs, stream.mimeType)
                if (targetHeight == 0 && tierForRanking >= ULTRA_HD_MIN_HEIGHT && profile.hwAv1) {
                    // For 4K representations when targetHeight is Auto, rank HW AV1 first.
                    when (family) {
                        VideoCodecFamily.AV1 -> 0
                        VideoCodecFamily.VP9 -> 1
                        VideoCodecFamily.HEVC -> 2
                        VideoCodecFamily.AVC -> 3
                        VideoCodecFamily.OTHER -> 4
                    }
                } else {
                    codecRank[family] ?: Int.MAX_VALUE
                }
            }.thenByDescending { effectiveResolutionTier(it) }
                .thenByDescending { it.fps ?: 0 }
                .thenByDescending { it.bitrate },
        )
    }

    /**
     * Picks the single optimal codec stream for a specific resolution tier (e.g., 720p, 1080p, 2160p),
     * handling both landscape (`1920x1080`) and portrait (`1080x1920` Shorts) streams accurately.
     */
    fun pickBestStreamForHeight(
        streams: List<EngineStreamFormat>,
        targetHeight: Int,
        profile: HardwareCodecProfile = getProfile(),
    ): EngineStreamFormat? {
        val exact = streams.filter {
            it.isVideo && it.url.isNotBlank() && effectiveResolutionTier(it) == targetHeight
        }
        val candidates = if (exact.isNotEmpty()) exact else streams.filter { it.isVideo && it.url.isNotBlank() }
        return selectAndRankVideoStreams(candidates, targetHeight, profile).firstOrNull()
    }

    private fun safeElapsedRealtime(): Long {
        return runCatching { SystemClock.elapsedRealtime() }.getOrElse { System.currentTimeMillis() }
    }

    companion object {
        private const val TAG = "HardwareCodecSelector"
        const val ULTRA_HD_MIN_HEIGHT = 1440

        private val FALLBACK_PROFILE = HardwareCodecProfile(
            hwAv1 = false,
            hwAv1LowLatency = false,
            hwVp9 = true,
            hwVp9LowLatency = false,
            hwAvc = true,
            hwAvcLowLatency = false,
        )

        /**
         * Returns the canonical resolution tier (short side) for both landscape (`1920x1080` -> 1080)
         * and portrait Shorts (`1080x1920` -> 1080, `720x1280` -> 720).
         */
        fun effectiveResolutionTier(stream: EngineStreamFormat): Int {
            val w = stream.width?.takeIf { it > 0 }
            val h = stream.height?.takeIf { it > 0 }
            if (w != null && h != null) return minOf(w, h)
            return h ?: w ?: 0
        }

        fun isPortrait(stream: EngineStreamFormat): Boolean {
            val w = stream.width ?: return false
            val h = stream.height ?: return false
            return w > 0 && h > w
        }

        fun familyToMimeType(family: VideoCodecFamily): String? {
            return when (family) {
                VideoCodecFamily.AV1 -> MimeTypes.VIDEO_AV1
                VideoCodecFamily.VP9 -> MimeTypes.VIDEO_VP9
                VideoCodecFamily.HEVC -> MimeTypes.VIDEO_H265
                VideoCodecFamily.AVC -> MimeTypes.VIDEO_H264
                VideoCodecFamily.OTHER -> null
            }
        }

        fun classifyCodec(codecs: String, mimeType: String): VideoCodecFamily {
            val c = codecs.lowercase().trim()
            val m = mimeType.lowercase().trim()
            val tokens = c.split(',').map { it.trim() }
            return when {
                tokens.any { it.startsWith("av01") } || m.contains("av01") || m == MimeTypes.VIDEO_AV1 -> VideoCodecFamily.AV1
                tokens.any { it.startsWith("vp9") || it.startsWith("vp09") } || m.contains("vp9") ||
                    m == MimeTypes.VIDEO_VP9 || (m.contains("webm") && c.isEmpty()) -> VideoCodecFamily.VP9
                tokens.any { it.startsWith("hev1") || it.startsWith("hvc1") } ||
                    m.contains("hevc") || m.contains("h265") || m == MimeTypes.VIDEO_H265 -> VideoCodecFamily.HEVC
                tokens.any { it.startsWith("avc1") || it.startsWith("avc3") } || c.contains("h264") ||
                    m.contains("avc") || m == MimeTypes.VIDEO_H264 -> VideoCodecFamily.AVC
                else -> VideoCodecFamily.OTHER
            }
        }
    }
}
