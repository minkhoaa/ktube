package com.ktuber.ktuber

import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Test

class ApkInstallDispatcherTest {
    @Test
    fun destructionDuringValidationRepliesOnceWithoutLaunching() = runBlocking {
        val activity = CoroutineScope(coroutineContext + Job())
        val entered = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val replied = CompletableDeferred<Unit>()
        val events = mutableListOf<String>()
        val operation = activity.dispatchApkInstall(
            validate = {
                entered.complete(Unit)
                release.await(5, TimeUnit.SECONDS)
                File("update.apk")
            },
            attached = { true },
            launchInstaller = { events.add("launch") },
            success = { events.add("success") },
            error = { code, _ ->
                events.add(code)
                replied.complete(Unit)
            },
        )
        try {
            withTimeout(3000) {
                entered.await()
                activity.cancel()
                replied.await()
            }
        } finally {
            release.countDown()
        }
        operation.join()
        assertEquals(listOf("ACTIVITY_DESTROYED"), events)
    }

    @Test
    fun detachedBeforeLaunchRejectsValidatedApk() = runBlocking {
        val events = mutableListOf<String>()
        dispatchApkInstall(
            validate = { File("update.apk") },
            attached = { false },
            launchInstaller = { events.add("launch") },
            success = { events.add("success") },
            error = { code, _ -> events.add(code) },
        ).join()
        assertEquals(listOf("ACTIVITY_DESTROYED"), events)
    }
}
