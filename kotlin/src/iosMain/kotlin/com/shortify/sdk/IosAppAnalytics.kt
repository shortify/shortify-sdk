@file:OptIn(kotlinx.cinterop.ExperimentalForeignApi::class, kotlinx.cinterop.BetaInteropApi::class)

package com.shortify.sdk

import kotlin.io.encoding.Base64
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.useContents
import kotlinx.cinterop.usePinned
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import platform.Foundation.*

/** App-private Application Support storage. Exclude the directory before writing into it. */
class IosAnalyticsStorage : AppAnalyticsStorage {
    private val files get() = NSFileManager.defaultManager

    private fun location(key: String): NSURL {
        val dir = checkNotNull(files.URLForDirectory(NSApplicationSupportDirectory, NSUserDomainMask,
            appropriateForURL = null, create = true, error = null)?.URLByAppendingPathComponent("ShortifyAnalytics", true))
        check(files.createDirectoryAtURL(dir, withIntermediateDirectories = true, attributes = null, error = null))
        check(dir.setResourceValue(NSNumber(bool = true), forKey = NSURLIsExcludedFromBackupKey, error = null))
        var name = Base64.UrlSafe.encode(key.encodeToByteArray())
        var parent = dir
        // Keep short names stable. Split long custom origins without truncating the scope.
        while (name.length > 240) {
            parent = checkNotNull(parent.URLByAppendingPathComponent("." + name.take(224), true))
            check(files.createDirectoryAtURL(parent, withIntermediateDirectories = true, attributes = null, error = null))
            name = name.drop(224)
        }
        return checkNotNull(parent.URLByAppendingPathComponent(name))
    }

    override suspend fun read(key: String): String? = withContext(Dispatchers.Default) {
        val url = location(key)
        if (!files.fileExistsAtPath(checkNotNull(url.path))) return@withContext null
        checkNotNull(NSString.stringWithContentsOfURL(url, NSUTF8StringEncoding, null))
    }

    override suspend fun replace(key: String, value: String?) = withContext(Dispatchers.Default) {
        val url = location(key)
        if (value != null) {
            val bytes = value.encodeToByteArray()
            val data = bytes.usePinned { NSData.create(bytes = it.addressOf(0), length = bytes.size.toULong()) }
            check(data.writeToURL(url, atomically = true))
        } else if (files.fileExistsAtPath(checkNotNull(url.path))) {
            check(files.removeItemAtURL(url, error = null))
        }
    }
}

internal val iosAnalyticsStorage = IosAnalyticsStorage()

/** Forward aggregate active/background transitions from the iOS app. Ignore inactive. */
@OptIn(kotlinx.cinterop.ExperimentalForeignApi::class)
fun DeepLinks.appAnalytics(appId: String): AppAnalytics = manualAppAnalytics(
    appId, iosAnalyticsStorage,
    NSBundle.mainBundle.objectForInfoDictionaryKey("CFBundleShortVersionString") as? String,
    NSProcessInfo.processInfo.operatingSystemVersion.useContents { majorVersion.toInt() },
)
