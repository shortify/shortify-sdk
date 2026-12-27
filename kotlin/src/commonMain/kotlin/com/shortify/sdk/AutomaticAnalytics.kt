package com.shortify.sdk

import kotlinx.coroutines.*

/** Serializes aggregate visibility with permission changes on the platform main thread.
 * No listener, file access or UUID before an explicit grant.
 */
internal class AutomaticAnalytics(
    val links: DeepLinks,
    val app: AppAnalytics,
    val scope: CoroutineScope,
    private val observe: (changed: (Boolean) -> Unit) -> (() -> Unit),
) : AutoCloseable {
    private var startup: AnalyticsOptions? = null
    private var detach: (() -> Unit)? = null
    private var decision = Consent.UNKNOWN
    private var history = InitialRun.UNKNOWN
    private var epoch = 0L

    fun initialize(options: AnalyticsOptions, ownsLinks: Boolean = false) {
        val first = startup
        if (first != null) {
            require(options.consent == Consent.DENIED || first == options) {
                "Conflicting analytics startup. Change permission with setConsent()"
            }
            if (options.consent == Consent.DENIED) scope.launch { setConsent(Consent.DENIED) }
            return
        }
        if (ownsLinks) {
            val unregister = app.release
            // Release the registry claim before closing the underlying client.
            app.release = { unregister(); links.close() }
        }
        startup = options
        history = options.initialRun
        scope.launch { setConsent(options.consent) }
    }

    suspend fun setConsent(next: Consent, initialRun: InitialRun = history): Boolean {
        if (!scope.isActive) return false
        if (next != Consent.GRANTED) {
            decision = next
            epoch++
            detach?.invoke()
            detach = null
            if (next == Consent.DENIED) {
                history = InitialRun.UNKNOWN
                return app.disableAndClear()
            }
            if (startup?.autoTrackOpens != false) app.suspendCollection()
            return app.status.state != AnalyticsState.CLEAR_FAILED
        }
        if (startup?.autoTrackOpens == false || app.status.state == AnalyticsState.CLEAR_FAILED) return false
        require(decision != Consent.GRANTED || history == initialRun) { "Conflicting initialRun for this grant" }
        decision = next
        history = initialRun
        val token = epoch
        app.enable(history)
        if (token != epoch || !scope.isActive || app.status.state == AnalyticsState.CLEAR_FAILED) return false
        if (detach == null) {
            detach = observe { visible ->
                scope.launch {
                    if (token == epoch) {
                        if (visible) app.foreground() else app.background()
                    }
                }
            }
        }
        return true
    }

    suspend fun enableLegacy(initialRun: InitialRun) {
        if (decision == Consent.GRANTED && history != initialRun) {
            app.conflictingHistory()
            return
        }
        setConsent(Consent.GRANTED, initialRun)
    }

    suspend fun retry(): Boolean {
        if (decision != Consent.GRANTED || !setConsent(Consent.GRANTED)) return false
        app.flush()
        return true
    }

    override fun close() {
        scope.launch {
            if (app.status.state == AnalyticsState.CLEAR_FAILED) return@launch
            epoch++
            detach?.invoke()
            detach = null
            if (app.closeAndRelease()) scope.cancel()
        }
    }
}
