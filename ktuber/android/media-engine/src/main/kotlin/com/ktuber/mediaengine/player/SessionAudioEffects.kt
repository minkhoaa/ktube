@file:Suppress("DEPRECATION") // Virtualizer is still the per-session effect on older Android releases.

package com.ktuber.mediaengine.player

import android.media.audiofx.AudioEffect
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.Virtualizer

/** Desired settings survive session changes, but DSP handles belong to one session only. */
internal class SessionAudioEffects {
    private var gains = emptyList<Double>()
    private var bassStrength = 0
    private var surroundStrength = 0
    private var session = 0
    private var eq: Equalizer? = null
    private var bass: BassBoost? = null
    private var surround: Virtualizer? = null
    val hasEqualizer get() = eq != null
    val hasGains get() = gains.isNotEmpty()
    val requested get() = hasGains || bassStrength > 0 || surroundStrength > 0

    fun configure(bands: List<Double>, bassBoost: Int, virtualizer: Int) {
        gains = bands.map { if (it.isFinite()) it else 0.0 }
            .takeIf { values -> values.any { kotlin.math.abs(it) >= 0.01 } }.orEmpty()
        bassStrength = bassBoost.coerceIn(0, 1000)
        surroundStrength = virtualizer.coerceIn(0, 1000)
    }

    fun bind(id: Int): Map<String, Any?> {
        if (session != id || !requested) release()
        val errors = mutableListOf<String>()
        var bassSupported: Boolean? = null
        var surroundSupported: Boolean? = null
        if (id > 0 && requested) {
            session = id
            if (!hasGains) {
                eq?.dispose()
                eq = null
            } else runCatching {
                val effect = eq ?: Equalizer(0, id).also { eq = it }
                val count = effect.numberOfBands.toInt()
                check(count > 0)
                val range = effect.bandLevelRange
                for (band in 0 until count) {
                    val level = (gains[band * gains.size / count] * 100).toInt()
                        .coerceIn(range[0].toInt(), range[1].toInt())
                    effect.setBandLevel(band.toShort(), level.toShort())
                }
                check(effect.setEnabled(true) == AudioEffect.SUCCESS)
            }.onFailure {
                eq?.dispose()
                eq = null
                errors.add("Equalizer")
            }
            if (bassStrength == 0) {
                bass?.dispose()
                bass = null
            } else {
                bassSupported = runCatching {
                    val effect = bass ?: BassBoost(0, id).also { bass = it }
                    check(effect.strengthSupported)
                    effect.setStrength(bassStrength.toShort())
                    check(effect.setEnabled(true) == AudioEffect.SUCCESS)
                }.onFailure {
                    bass?.dispose()
                    bass = null
                    errors.add("Bass Boost")
                }.isSuccess
            }
            if (surroundStrength == 0) {
                surround?.dispose()
                surround = null
            } else {
                surroundSupported = runCatching {
                    val effect = surround ?: Virtualizer(0, id).also { surround = it }
                    check(effect.strengthSupported)
                    effect.setStrength(surroundStrength.toShort())
                    check(effect.setEnabled(true) == AudioEffect.SUCCESS)
                }.onFailure {
                    surround?.dispose()
                    surround = null
                    errors.add("Virtualizer")
                }.isSuccess
            }
        }
        return mapOf(
            "applied" to (!requested || (id > 0 && errors.isEmpty())),
            "bassBoostSupported" to bassSupported,
            "virtualizerSupported" to surroundSupported,
            "error" to errors.takeIf { it.isNotEmpty() }?.joinToString(),
        )
    }

    private fun AudioEffect.dispose() {
        runCatching { enabled = false }
        runCatching { release() }
    }

    fun release() {
        eq?.dispose()
        bass?.dispose()
        surround?.dispose()
        eq = null
        bass = null
        surround = null
        session = 0
    }
}
