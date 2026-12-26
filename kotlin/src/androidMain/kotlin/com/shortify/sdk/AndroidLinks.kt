package com.shortify.sdk

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Pass the launch Intent and subsequent onNewIntent callbacks here. Never forward the Intent or its extras. */
suspend fun LinkClient.handleIntent(intent: Intent?, host: String): ResolvedLink? {
    if (intent?.action != Intent.ACTION_VIEW) return null
    return handleLink(intent.dataString ?: return null, host)
}

/** For apps that already use the Play Install Referrer service. Never forward unrelated referrer fields. */
fun playAttributionFromReferrer(raw: String?): Attribution? {
    if (raw.isNullOrBlank() || raw.length > 8192) return null
    val key = "shortify_attribution_id"
    fun read(text: String) = Uri.parse("https://localhost/?" + text.removePrefix("?"))
        .getQueryParameters(key).singleOrNull()
    return playAttributionId(read(if ('=' in raw) raw else Uri.decode(raw)))
}

/**
 * Only request this after consent, on an install from Google Play. Null means unsupported,
 * unavailable, timed out or organic. Only the Shortify ID leaves this helper.
 */
suspend fun playAttribution(context: Context, timeoutMillis: Long = 3_000): Attribution? =
    withTimeoutOrNull(timeoutMillis) {
        val client = InstallReferrerClient.newBuilder(context.applicationContext).build()
        val setup = CompletableDeferred<Boolean>()
        try {
            client.startConnection(object : InstallReferrerStateListener {
                override fun onInstallReferrerSetupFinished(responseCode: Int) {
                    setup.complete(responseCode == InstallReferrerClient.InstallReferrerResponse.OK)
                }
                override fun onInstallReferrerServiceDisconnected() { setup.complete(false) }
            })
            if (!setup.await()) return@withTimeoutOrNull null
            val raw = withContext(Dispatchers.IO) { client.installReferrer.installReferrer }
            playAttributionFromReferrer(raw)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        } finally {
            try {
                client.endConnection()
            } catch (_: IllegalArgumentException) {
                // The Play service may already have disconnected.
            }
        }
    }
