package com.ktuber.ktuber

import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

internal fun CoroutineScope.dispatchApkInstall(
    validate: () -> File?,
    attached: () -> Boolean,
    launchInstaller: (File) -> Unit,
    success: (Boolean) -> Unit,
    error: (String, String) -> Unit,
) = launch(start = CoroutineStart.UNDISPATCHED) {
    val replied = AtomicBoolean()
    fun reply(block: () -> Unit) {
        if (replied.compareAndSet(false, true)) block()
    }
    fun detached() = reply { error("ACTIVITY_DESTROYED", "Installer activity detached") }

    val apk = try {
        ensureActive()
        async(Dispatchers.IO) {
            try {
                validate()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
        }.await()
    } catch (_: CancellationException) {
        return@launch detached()
    }
    when {
        !attached() -> detached()
        apk == null -> reply { error("invalid", "Invalid APK location, package or signing identity") }
        else -> reply { success(runCatching { launchInstaller(apk) }.isSuccess) }
    }
}
