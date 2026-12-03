package com.rainclash.packages

import android.Manifest
import android.content.pm.ApplicationInfo
import android.content.pm.ComponentInfo
import android.content.pm.PackageManager
import android.os.Build
import com.android.tools.smali.dexlib2.dexbacked.DexBackedDexFile
import com.rainclash.models.InstalledPackage
import java.io.File
import java.util.Locale
import java.util.zip.ZipFile

internal class PackageResolver(
    private val packageManager: PackageManager,
    private val appPackageName: String,
) {
    private val matcher = DomesticPackageMatcher { path ->
        packageManager.getResourcesForApplication(appPackageName).assets.open(path)
    }

    private val cacheLock = Any()

    @Volatile
    private var cachedPackages: List<InstalledPackage>? = null

    val installedPackages: List<InstalledPackage>
        get() = cachedPackages ?: synchronized(cacheLock) {
            cachedPackages ?: loadPackages().also { cachedPackages = it }
        }

    val isInstalledAppsPermissionSupported: Boolean by lazy {
        runCatching { packageManager.getPermissionInfo(GET_INSTALLED_APPS, 0) }.isSuccess
    }

    fun hasInstalledAppsPermission(): Boolean = !isInstalledAppsPermissionSupported ||
        packageManager.checkPermission(GET_INSTALLED_APPS, appPackageName) ==
        PackageManager.PERMISSION_GRANTED

    fun invalidate() {
        synchronized(cacheLock) { cachedPackages = null }
    }

    fun getDomesticPackageNames(regionCode: String): List<String> {
        val normalizedRegionCode = regionCode.trim().lowercase(Locale.ROOT)
        if (normalizedRegionCode !in matcher.domesticRegions) {
            return emptyList()
        }
        return installedPackages
            .map { it.packageName }
            .filter { isDomesticPackage(it, normalizedRegionCode) }
    }

    private fun loadPackages(): List<InstalledPackage> {
        val flags = PackageManager.GET_PERMISSIONS
        val packages = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getInstalledPackages(
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstalledPackages(flags)
        }
        return packages.asSequence()
            .filter { info ->
                info.packageName != appPackageName && info.packageName != ANDROID_PACKAGE_NAME
            }
            .map { info ->
                InstalledPackage(
                    packageName = info.packageName,
                    label = info.applicationInfo?.loadLabel(packageManager)?.toString()
                        ?: info.packageName,
                    system = info.applicationInfo?.let { applicationInfo ->
                        applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM != 0
                    } == true,
                    internet = info.requestedPermissions
                        ?.contains(Manifest.permission.INTERNET) == true,
                    lastUpdateTime = info.lastUpdateTime,
                )
            }.toList()
    }

    private fun isDomesticPackage(packageName: String, regionCode: String): Boolean {
        if (matcher.isSkipped(packageName)) {
            return false
        }
        if (matcher.matchesExplicit(packageName, regionCode)) {
            return true
        }
        if (matcher.matchesNamePrefix(packageName, regionCode)) {
            return true
        }
        if (!matcher.hasClassSignatures(regionCode)) {
            return false
        }

        return runCatching {
            val packageInfo = getPackageInfo(packageName)
            packageInfo.componentNames().any { matcher.matchesClass(it, regionCode) } ||
                packageInfo.applicationInfo?.publicSourceDir
                    ?.let { scanArchive(it, regionCode) } == true
        }.getOrDefault(false)
    }

    private fun getPackageInfo(packageName: String) = if (
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
    ) {
        packageManager.getPackageInfo(
            packageName,
            PackageManager.PackageInfoFlags.of(PACKAGE_INFO_FLAGS.toLong()),
        )
    } else {
        @Suppress("DEPRECATION")
        packageManager.getPackageInfo(packageName, PACKAGE_INFO_FLAGS)
    }

    private fun android.content.pm.PackageInfo.componentNames(): Sequence<String> = sequence {
        yieldAll(services.orEmpty().asSequence().map(ComponentInfo::name))
        yieldAll(activities.orEmpty().asSequence().map(ComponentInfo::name))
        yieldAll(receivers.orEmpty().asSequence().map(ComponentInfo::name))
        yieldAll(providers.orEmpty().asSequence().map(ComponentInfo::name))
    }

    private fun scanArchive(sourcePath: String, regionCode: String): Boolean =
        ZipFile(File(sourcePath)).use { archive ->
            if (archive.entries().asSequence().any { it.name.startsWith("firebase-") }) {
                return false
            }
            archive.entries().asSequence()
                .filter { entry ->
                    entry.name.startsWith("classes") && entry.name.endsWith(".dex")
                }.any { entry ->
                    if (entry.size > MAX_DEX_SIZE_BYTES) {
                        return@any false
                    }
                    val dexFile = archive.getInputStream(entry).buffered().use { input ->
                        DexBackedDexFile.fromInputStream(null, input)
                    }
                    dexFile.classes.any { clazz ->
                        matcher.matchesClass(matcher.classNameOf(clazz.type), regionCode)
                    }
                }
        }

    companion object {
        const val GET_INSTALLED_APPS = "com.android.permission.GET_INSTALLED_APPS"

        private const val ANDROID_PACKAGE_NAME = "android"
        private const val MAX_DEX_SIZE_BYTES = 15_000_000L

        private val PACKAGE_INFO_FLAGS = PackageManager.GET_ACTIVITIES or
            PackageManager.GET_SERVICES or
            PackageManager.GET_RECEIVERS or
            PackageManager.GET_PROVIDERS
    }
}
