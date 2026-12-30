package com.ktuber.mediaengine.sabr

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.source.MediaSource
import com.ktuber.mediaengine.extractor.EngineStreamManifest
import kotlinx.coroutines.CancellationException

data class ResolvedStreamSource @OptIn(UnstableApi::class) constructor(
    val mediaSource: MediaSource,
    val providerName: String,
    val priority: Int,
    val presentationType: PresentationType = PresentationType.SINGLE_STREAM,
    val candidateId: String = "$providerName:$presentationType",
    val isLivePresentation: Boolean = false,
    val remainingCandidateIds: Set<String> = emptySet(),
)

@OptIn(UnstableApi::class)
class StreamSourceResolver(
    providers: List<StreamSourceProvider>,
) {
    private val orderedProviders: List<StreamSourceProvider> = providers.sortedBy { it.priority }

    fun resolveCandidates(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
    ): List<StreamSourceCandidate> {
        if (manifest.isUnavailable) return emptyList()
        val candidates = ArrayList<StreamSourceCandidate>()
        for (provider in orderedProviders) {
            try {
                candidates.addAll(provider.resolveCandidates(manifest, dataSourceFactory))
            } catch (ce: CancellationException) {
                throw ce
            } catch (err: Exception) {
                Log.w(TAG, "Provider ${provider.providerName} planning failed: ${err.javaClass.simpleName}")
            }
        }
        return candidates.distinctBy { it.id }
    }

    fun materializeCandidate(
        candidate: StreamSourceCandidate,
        videoId: String,
    ): ResolvedStreamSource? {
        val source = try {
            candidate.createMediaSource()
        } catch (ce: CancellationException) {
            throw ce
        } catch (err: Exception) {
            Log.w(TAG, "${candidate.presentationType} construction failed for $videoId: ${err.javaClass.simpleName}")
            null
        } ?: return null
        return ResolvedStreamSource(
            mediaSource = source,
            providerName = candidate.providerName,
            priority = candidate.priority,
            presentationType = candidate.presentationType,
            candidateId = candidate.id,
            isLivePresentation = candidate.isLivePresentation,
        )
    }

    fun resolve(
        manifest: EngineStreamManifest,
        dataSourceFactory: DataSource.Factory,
        excludedCandidateIds: Set<String> = emptySet(),
        eligibleCandidateIds: Set<String>? = null,
        freshEquivalentId: String? = null,
        excludedVideoMimes: Set<String> = emptySet(),
    ): ResolvedStreamSource? {
        val filtered = if (excludedVideoMimes.isEmpty()) manifest else manifest.copy(
            videoStreams = manifest.videoStreams.filterNot { MimeTypes.getVideoMediaMimeType(it.codecs) in excludedVideoMimes },
            progressiveStreams = manifest.progressiveStreams.filterNot { MimeTypes.getVideoMediaMimeType(it.codecs) in excludedVideoMimes },
        )
        val plan = resolveCandidates(filtered, dataSourceFactory).map { candidate ->
            val changed = when (candidate.presentationType) {
                PresentationType.SABR,
                PresentationType.VOD_IN_MEMORY_DASH,
                PresentationType.VOD_MERGED_PROGRESSIVE ->
                    filtered.videoStreams.size != manifest.videoStreams.size
                PresentationType.VOD_MUXED_PROGRESSIVE -> filtered.progressiveStreams.size != manifest.progressiveStreams.size
                else -> false
            }
            if (changed) candidate.copy(id = candidate.id + ":without=" + excludedVideoMimes.sorted().joinToString())
            else candidate
        }
        val candidates = plan.filterTo(mutableListOf()) {
            it.id !in excludedCandidateIds && (eligibleCandidateIds == null || it.id in eligibleCandidateIds)
        }
        val alternatives = candidates.size
        if (freshEquivalentId != null && freshEquivalentId in excludedCandidateIds) {
            plan.firstOrNull { it.id == freshEquivalentId }?.let(candidates::add)
        }
        for ((index, candidate) in candidates.withIndex()) {
            val resolved = materializeCandidate(candidate, manifest.videoId) ?: continue
            val remaining = candidates.take(alternatives).drop(index + 1).filter {
                it.presentationType != PresentationType.SINGLE_STREAM &&
                    it.presentationType != PresentationType.EXPLICIT_AUDIO_ONLY
            }.mapTo(linkedSetOf()) { it.id }
            return resolved.copy(remainingCandidateIds = remaining)
        }
        return null
    }

    companion object {
        private const val TAG = "StreamSourceResolver"
    }
}
