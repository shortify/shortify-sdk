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

/** Call from the main thread. Only this optional adapter needs lifecycle-process. */
class AndroidAppAnalytics internal constructor(
    private val application: Application,
    private val analytics: AppAnalytics,
) : AutoCloseable {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var attached = false
    private val observer = LifecycleEventObserver { _, event ->
        when (event) {
            Lifecycle.Event.ON_START -> scope.launch { analytics.foreground() }
            Lifecycle.Event.ON_STOP -> scope.launch { analytics.background() }
            else -> Unit
        }
    }

    @JvmOverloads
    fun enable(initialRun: InitialRun = InitialRun.UNKNOWN) {
        check(Looper.myLooper() === Looper.getMainLooper())
        if (!isMain(application)) return
        scope.launch { analytics.enable(initialRun) }
        if (!attached) {
            attached = true
            ProcessLifecycleOwner.get().lifecycle.addObserver(observer)
        }
    }

    private fun detach() {
        if (attached) {
            attached = false
            ProcessLifecycleOwner.get().lifecycle.removeObserver(observer)
        }
    }

    fun disableAndClear(): CompletableFuture<Boolean> {
        check(Looper.myLooper() === Looper.getMainLooper())
        detach()
        return if (isMain(application)) scope.future { analytics.disableAndClear() }
        else CompletableFuture.completedFuture(true)
    }

    fun flush() = scope.future { analytics.flush() }
    fun installationIdForErasure() = scope.future { analytics.installationIdForErasure() }

    override fun close() {
        scope.launch {
            detach()
            analytics.close()
            scope.cancel()
        }
    }
}

fun DeepLinks.appAnalytics(
    application: Application,
    appId: String,
    appVersion: String? = null,
    onIssue: (AnalyticsIssue) -> Unit = {},
): AndroidAppAnalytics = controller(appId) {
    val release = appVersion ?: runCatching {
        @Suppress("DEPRECATION")
        application.packageManager.getPackageInfo(application.packageName, 0).versionName
    }.getOrNull()
    AndroidAppAnalytics(application, AppAnalytics(this, appId, AndroidAnalyticsStorage(application), release,
        Build.VERSION.RELEASE.substringBefore('.').toIntOrNull(), onIssue))
}
