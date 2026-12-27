@file:OptIn(kotlinx.cinterop.ExperimentalForeignApi::class)

package com.shortify.sdk

import kotlinx.cinterop.useContents
import kotlinx.coroutines.*
import platform.Foundation.*
import platform.UIKit.*

/** UIKit or SwiftUI host. Create on the main thread, outside an app extension. */
object Shortify {
    fun initialize(
        appId: String, appKey: String, config: ShortifyConfig = ShortifyConfig(),
        analytics: AnalyticsOptions = AnalyticsOptions(),
    ): IosShortify {
        check(NSThread.isMainThread) { "Use the main thread" }
        val links = DeepLinks(appKey, config)
        try {
            val sdk = links.controller(appId, iosAnalyticsStorage) { release ->
                val app = AppAnalytics(links, appId, iosAnalyticsStorage,
                    NSBundle.mainBundle.objectForInfoDictionaryKey("CFBundleShortVersionString") as? String,
                    NSProcessInfo.processInfo.operatingSystemVersion.useContents { majorVersion.toInt() })
                app.release = release
                IosShortify(AutomaticAnalytics(links, app,
                    CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), ::observeVisibility))
            }
            if (sdk.links !== links) links.close()
            sdk.owner.initialize(analytics, ownsLinks = sdk.links === links)
            return sdk
        } catch (error: Throwable) {
            links.close()
            throw error
        }
    }
}

class IosShortify internal constructor(internal val owner: AutomaticAnalytics) : AutoCloseable {
    val links get() = owner.links
    val status get() = owner.app.status

    fun observeStatus(listener: (AnalyticsStatus) -> Unit): AutoCloseable {
        val job = owner.scope.launch {
            owner.app.changes.collect { try { listener(it) } catch (_: Exception) { /* host listener */ } }
        }
        return AutoCloseable { job.cancel() }
    }
    suspend fun setConsent(consent: Consent, initialRun: InitialRun? = null) = withContext(Dispatchers.Main.immediate) {
        if (initialRun == null) owner.setConsent(consent) else owner.setConsent(consent, initialRun)
    }
    suspend fun retry() = withContext(Dispatchers.Main.immediate) { owner.retry() }
    suspend fun flush() = owner.app.flush()
    suspend fun installationIdForErasure() = owner.app.installationIdForErasure()
    override fun close() = owner.close()
}

private fun observeVisibility(changed: (Boolean) -> Unit): () -> Unit {
    val center = NSNotificationCenter.defaultCenter
    fun update(excluding: UIScene? = null) {
        // SwiftUI can construct its App before UIApplicationMain. UIKit declares
        // the singleton non-null, but it can still be nil during that interval.
        // Resolve it again on each notification instead of keeping a nil receiver.
        val current: UIApplication? = UIApplication.sharedApplication
        val application = current ?: return
        val connected: Set<*>? = application.connectedScenes
        val scenes = connected?.filterIsInstance<UIScene>()?.filterNot { it == excluding } ?: return
        when {
            scenes.isEmpty() && excluding == null -> when (application.applicationState) {
                UIApplicationState.UIApplicationStateActive -> changed(true)
                UIApplicationState.UIApplicationStateBackground -> changed(false)
                else -> Unit
            }
            scenes.any { it.activationState == UISceneActivationStateForegroundActive } -> changed(true)
            scenes.none { it.activationState == UISceneActivationStateForegroundInactive } -> changed(false)
        }
    }
    val tokens = listOf(UISceneDidActivateNotification, UISceneDidEnterBackgroundNotification,
        UISceneDidDisconnectNotification, UIApplicationDidBecomeActiveNotification,
        UIApplicationDidEnterBackgroundNotification).map { name ->
        center.addObserverForName(name, null, NSOperationQueue.mainQueue) { event ->
            update(if (name == UISceneDidDisconnectNotification) event?.`object` as? UIScene else null)
        }
    }
    update()
    return { tokens.forEach { center.removeObserver(it) } }
}
