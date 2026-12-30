package com.ktuber.mediaengine.player

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import java.util.concurrent.CopyOnWriteArraySet

@OptIn(UnstableApi::class)
class EngineSessionPlayer(
    private val engine: KtuberMedia3Engine,
    private val output: ExoPlayer,
) : ForwardingPlayer(output) {
    private val slot = KtuberMedia3Engine.SLOT_MAIN
    private val commandListeners = CopyOnWriteArraySet<Player.Listener>()
    private fun ownsSlot() = engine.getPlayerOrNull(slot) === output
    private fun queueCommandsEnabled() = engine.isQueueCommandsEnabled()

    override fun addListener(listener: Player.Listener) {
        commandListeners.add(listener)
        super.addListener(listener)
    }

    override fun removeListener(listener: Player.Listener) {
        commandListeners.remove(listener)
        super.removeListener(listener)
    }

    fun notifyAvailableCommandsChanged() {
        val commands = availableCommands
        commandListeners.forEach { listener ->
            runCatching { listener.onAvailableCommandsChanged(commands) }
        }
    }

    override fun prepare() {
        if (ownsSlot() && !engine.isTransitionPending(slot)) super.prepare()
    }

    override fun play() { if (ownsSlot()) engine.resume(slot) }
    override fun pause() { if (ownsSlot()) engine.pause(slot) }
    override fun stop() { if (ownsSlot()) engine.stop(slot) }
    override fun setPlayWhenReady(playWhenReady: Boolean) = if (playWhenReady) play() else pause()

    override fun seekTo(positionMs: Long) {
        if (!ownsSlot()) return
        if (positionMs == C.TIME_UNSET) seekToDefaultPosition() else engine.seekTo(slot, positionMs)
    }

    override fun seekTo(mediaItemIndex: Int, positionMs: Long) {
        if (mediaItemIndex == 0) seekTo(positionMs)
    }

    override fun seekToDefaultPosition() {
        if (ownsSlot() && !engine.isTransitionPending(slot)) super.seekToDefaultPosition()
    }

    override fun seekToDefaultPosition(mediaItemIndex: Int) {
        if (mediaItemIndex == 0) seekToDefaultPosition()
    }

    private fun seekBy(deltaMs: Long) {
        if (!ownsSlot()) return
        val base = engine.getSlotSnapshot(slot)?.get("positionMs") as? Long ?: return
        seekTo((base + deltaMs).coerceAtLeast(0L))
    }

    override fun seekBack() = seekBy(-seekBackIncrement)
    override fun seekForward() = seekBy(seekForwardIncrement)

    override fun getAvailableCommands(): Player.Commands {
        val builder = super.getAvailableCommands().buildUpon()
        if (queueCommandsEnabled()) {
            builder
                .add(Player.COMMAND_SEEK_TO_NEXT)
                .add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                .add(Player.COMMAND_SEEK_TO_PREVIOUS)
                .add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
        } else {
            builder
                .remove(Player.COMMAND_SEEK_TO_NEXT)
                .remove(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
                .remove(Player.COMMAND_SEEK_TO_PREVIOUS)
                .remove(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
        }
        return builder.build()
    }

    override fun isCommandAvailable(command: Int) = availableCommands.contains(command)
    override fun seekToNext() { if (ownsSlot() && queueCommandsEnabled()) engine.sendMediaAction("next") }
    override fun seekToNextMediaItem() = seekToNext()
    override fun seekToPrevious() { if (ownsSlot() && queueCommandsEnabled()) engine.sendMediaAction("previous") }
    override fun seekToPreviousMediaItem() = seekToPrevious()
}
