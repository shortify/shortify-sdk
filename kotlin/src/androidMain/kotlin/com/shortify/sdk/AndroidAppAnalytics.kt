package com.shortify.sdk

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.os.Build
import android.os.Looper
import android.os.Process
import android.util.AtomicFile
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ProcessLifecycleOwner
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CompletableFuture
import kotlinx.coroutines.*
import kotlinx.coroutines.future.future
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Atomic, main-process storage excluded from device backups. */
class AndroidAnalyticsStorage(private val application: Application) : AppAnalyticsStorage {
    // AtomicFile.openRead may recover or discard an interrupted write. Never
    // read during replacement, even through a different storage instance.
    private companion object { val files = Mutex() }

    private fun file(key: String): AtomicFile {
        val digest = MessageDigest.getInstance("SHA-256").digest(key.encodeToByteArray()).toHexString()
        return AtomicFile(File(application.noBackupFilesDir, "shortify-opens-$digest.json"))
    }

    override suspend fun read(key: String): String? = withContext(Dispatchers.IO) {
        files.withLock {
            val file = file(key)
            val base = file.baseFile
            if (!base.exists() && !File(base.path + ".bak").exists()) return@withLock null
            file.openRead().use { it.readBytes().decodeToString(throwOnInvalidSequence = true) }
        }
    }

    override suspend fun replace(key: String, value: String?): Unit = withContext(Dispatchers.IO) {
        files.withLock {
            val file = file(key)
            if (value == null) {
                file.delete()
                check(listOf("", ".bak", ".new").none { File(file.baseFile.path + it).exists() })
            } else {
                val bytes = value.encodeToByteArray()
                val stream = file.startWrite()
                try {
                    stream.write(bytes)
                    file.finishWrite(stream)
                } catch (failure: Exception) {
                    file.failWrite(stream)
                    throw failure
                }
                // Android can log a failed rename without throwing.
                check(file.readFully().contentEquals(bytes))
            }
        }
    }
}

private fun isMain(application: Application): Boolean {
    val process = if (Build.VERSION.SDK_INT >= 28) Application.getProcessName() else {
        val manager = application.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        manager.runningAppProcesses?.firstOrNull { it.pid == Process.myPid() }?.processName
    }
    return process == application.applicationInfo.processName
}

/** Main-thread application owner for both Kotlin and Java. */
class AndroidAppAnalytics internal constructor(
    private val application: Application,
    internal val owner: AutomaticAnalytics,
) : AutoCloseable {
    val links get() = owner.links
    val asyncLinks by lazy { AsyncDeepLinks(links) }
    val status get() = owner.app.status

    fun observeStatus(listener: (AnalyticsStatus) -> Unit): AutoCloseable {
        val job = owner.scope.launch {
            owner.app.changes.collect { try { listener(it) } catch (_: Exception) { /* host listener */ } }
        }
        return AutoCloseable { job.cancel() }
    }

    private fun main() {
        check(Looper.myLooper() === Looper.getMainLooper()) { "Use the main thread" }
    }

    internal fun initialize(options: AnalyticsOptions, ownsLinks: Boolean) {
        main()
        if (isMain(application)) owner.initialize(options, ownsLinks)
    }

    @JvmOverloads
    fun enable(initialRun: InitialRun = InitialRun.UNKNOWN) {
        // Keep the original low-level API idempotent even on repeated lifecycle callbacks.
        main()
        if (isMain(application)) owner.scope.launch { owner.enableLegacy(initialRun) }
    }

    @JvmOverloads
    fun setConsent(consent: Consent, initialRun: InitialRun? = null): CompletableFuture<Boolean> {
        main()
        if (!isMain(application)) return CompletableFuture.completedFuture(false)
        return owner.scope.future {
            if (initialRun == null) owner.setConsent(consent) else owner.setConsent(consent, initialRun)
        }
    }

    fun retry() = owner.scope.future { owner.retry() }
    fun disableAndClear() = setConsent(Consent.DENIED)
    fun flush() = owner.scope.future { owner.app.flush() }
    fun installationIdForErasure() = owner.scope.future { owner.app.installationIdForErasure() }
    override fun close() = owner.close()
}

fun DeepLinks.appAnalytics(
    application: Application,
    appId: String,
    appVersion: String? = null,
    onIssue: (AnalyticsIssue) -> Unit = {},
): AndroidAppAnalytics = controller(appId, application) { release ->
    val version = appVersion ?: runCatching {
        @Suppress("DEPRECATION")
        application.packageManager.getPackageInfo(application.packageName, 0).versionName
    }.getOrNull()
    val app = AppAnalytics(this, appId, AndroidAnalyticsStorage(application), version,
        Build.VERSION.RELEASE.substringBefore('.').toIntOrNull(), onIssue)
    app.release = release
    val owner = AutomaticAnalytics(this, app, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)) { changed ->
        // ProcessLifecycleOwner replays ON_START when attaching to a visible app.
        val lifecycle = ProcessLifecycleOwner.get().lifecycle
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> changed(true)
                Lifecycle.Event.ON_STOP -> changed(false)
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        return@AutomaticAnalytics { lifecycle.removeObserver(observer) }
    }
    AndroidAppAnalytics(application, owner)
}

object Shortify {
    /** Call in Application.onCreate. App opens are opt-in and never consume link attribution. */
    @JvmStatic
    @JvmOverloads
    fun initialize(
        application: Application, appId: String, appKey: String,
        config: ShortifyConfig = ShortifyConfig(), analytics: AnalyticsOptions = AnalyticsOptions(),
    ): AndroidAppAnalytics {
        check(Looper.myLooper() === Looper.getMainLooper()) { "Use the main thread" }
        val links = DeepLinks(appKey, config)
        try {
            val sdk = links.appAnalytics(application, appId)
            if (sdk.links !== links) links.close()
            sdk.initialize(analytics, ownsLinks = sdk.links === links)
            return sdk
        } catch (error: Throwable) {
            links.close()
            throw error
        }
    }
}
