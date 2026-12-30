package com.ktuber.ktuber

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import java.io.File
import java.security.MessageDigest

internal data class ApkIdentity(
    val packageName: String,
    val signers: Set<String>,
    val history: List<String> = emptyList(),
)

internal object ApkInstallValidator {
    fun validate(context: Context, path: String): File? {
        val pm = context.packageManager
        val name = context.packageName
        @Suppress("DEPRECATION")
        val flags = if (Build.VERSION.SDK_INT >= 28) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

        return validate(context.cacheDir, path, name, archive = { apk ->
            @Suppress("DEPRECATION")
            val info = if (Build.VERSION.SDK_INT >= 33) {
                pm.getPackageArchiveInfo(apk.path, PackageManager.PackageInfoFlags.of(flags.toLong()))
            } else {
                pm.getPackageArchiveInfo(apk.path, flags)
            }
            info?.identity()
        }, installed = {
            @Suppress("DEPRECATION")
            val info = if (Build.VERSION.SDK_INT >= 33) {
                pm.getPackageInfo(name, PackageManager.PackageInfoFlags.of(flags.toLong()))
            } else {
                pm.getPackageInfo(name, flags)
            }
            info.identity()
        })
    }

    fun validate(
        cacheDir: File,
        path: String,
        packageName: String,
        archive: (File) -> ApkIdentity?,
        installed: () -> ApkIdentity?,
    ): File? {
        try {
            val root = File(cacheDir.canonicalFile, "updates")
            val apk = File(path).canonicalFile
            if (root != root.canonicalFile || !apk.path.startsWith(root.path + File.separator) ||
                !apk.isFile || !apk.canRead() || !apk.extension.equals("apk", ignoreCase = true)
            ) return null

            val candidate = archive(apk) ?: return null
            if (candidate.packageName != packageName) return null
            val current = installed() ?: return null
            if (current.packageName != packageName ||
                current.signers.isEmpty() || candidate.signers.isEmpty()
            ) return null

            if (candidate.signers == current.signers) return apk
            val oldKey = current.signers.singleOrNull() ?: return null
            val newKey = candidate.signers.singleOrNull() ?: return null
            return apk.takeIf { candidate.history.lastOrNull() == newKey && oldKey in candidate.history }
        } catch (_: Exception) {
            return null
        }
    }

    private fun Signature.sha256(): String {
        val bytes = toByteArray()
        require(bytes.isNotEmpty())
        return MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.identity(): ApkIdentity? {
        if (Build.VERSION.SDK_INT < 28) {
            return ApkIdentity(packageName, signatures?.map { it.sha256() }?.toSet() ?: return null)
        }
        val info = signingInfo ?: return null
        val signers = info.apkContentsSigners?.map { it.sha256() }?.toSet() ?: return null
        if (info.hasMultipleSigners()) {
            return if (signers.size > 1) ApkIdentity(packageName, signers) else null
        }
        if (signers.size != 1) return null
        val history = info.signingCertificateHistory?.map { it.sha256() }.orEmpty()
        return ApkIdentity(packageName, signers, history)
    }
}
