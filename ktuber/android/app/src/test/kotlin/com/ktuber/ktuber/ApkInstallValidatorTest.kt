package com.ktuber.ktuber

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ApkInstallValidatorTest {
    @get:Rule val cache = TemporaryFolder()
    private val app = ApkIdentity("com.ktuber.ktuber", setOf("A"))

    private fun check(
        candidate: ApkIdentity?,
        current: ApkIdentity? = app,
        file: File = File(cache.root, "updates/app.apk").apply {
            parentFile!!.mkdirs()
            createNewFile()
        },
    ) = ApkInstallValidator.validate(cache.root, file.path, app.packageName, { candidate }, { current })

    @Test fun matchingPackageAndSigner() {
        assertEquals(File(cache.root, "updates/app.apk").canonicalFile, check(app))
    }

    @Test fun wrongPackage() {
        assertNull(check(app.copy(packageName = "other.app")))
    }

    @Test fun unreadableArchive() {
        assertNull(check(null))
    }

    @Test fun wrongOrMissingSigner() {
        assertNull(check(app.copy(signers = setOf("B"))))
        assertNull(check(app.copy(signers = emptySet())))
        assertNull(check(app, app.copy(signers = emptySet())))
        assertNull(check(app, null))
    }

    @Test fun multipleSignersRequireAnExactSet() {
        val multi = app.copy(signers = setOf("A", "B"))
        assertNull(check(multi))
        assertNull(check(app, multi))
        assertEquals("app.apk", check(multi, multi)?.name)
    }

    @Test fun onlyForwardRotationIsAccepted() {
        val rotated = app.copy(signers = setOf("B"), history = listOf("A", "B"))
        assertEquals("app.apk", check(rotated)?.name)
        assertNull(check(app, rotated))
        assertNull(check(rotated, app.copy(signers = setOf("C"), history = listOf("A", "C"))))
    }

    @Test fun rejectsPathsOutsideUpdatesAndWrongExtension() {
        cache.newFolder("updates")
        assertNull(check(app, file = cache.newFile("updates/not.apk.part")))
        assertNull(check(app, file = cache.newFile("outside.apk")))
        assertNull(check(app, file = File(cache.root, "updates/../outside.apk")))
        assertNull(check(app, file = File(cache.root, "updates/missing.apk")))
    }
}
