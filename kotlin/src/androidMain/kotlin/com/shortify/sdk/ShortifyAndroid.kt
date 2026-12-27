package com.shortify.sdk

import android.content.Context
import android.app.Application
import android.content.Intent
import java.util.concurrent.CompletableFuture
import kotlinx.coroutines.*
import kotlinx.coroutines.future.future
import kotlinx.serialization.json.JsonObject

/** Java entry points. Cancelling the future cancels its coroutine. Close the client with its owner. */
object ShortifyAndroid {
    @JvmStatic
    @JvmOverloads
    fun initialize(
        application: Application, appId: String, appKey: String,
        config: ShortifyConfig = ShortifyConfig(), analytics: AnalyticsOptions = AnalyticsOptions(),
    ) = Shortify.initialize(application, appId, appKey, config, analytics)

    @JvmStatic
    @JvmOverloads
    fun shortLinks(clientKey: String, config: ShortifyConfig = ShortifyConfig()) =
        AsyncLinks(ShortLinks(clientKey, config))

    @JvmStatic
    @JvmOverloads
    fun deepLinks(appKey: String, config: ShortifyConfig = ShortifyConfig()) =
        AsyncDeepLinks(DeepLinks(appKey, config))
}

open class AsyncLinks internal constructor(private val client: LinkClient) : AutoCloseable {
    protected val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    fun handleIntent(intent: Intent, host: String) = scope.future { client.handleIntent(intent, host) }
    fun resolve(url: String) = scope.future { client.resolve(url) }
    fun resolveId(id: String) = scope.future { client.resolve(LinkRef.id(id)) }
    @JvmOverloads
    fun click(url: String, context: ClickContext = ClickContext()) = scope.future { client.click(url, context) }
    @JvmOverloads
    fun clickId(linkId: String, context: ClickContext = ClickContext()) =
        scope.future { client.click(LinkRef.id(linkId), context) }
    fun publish(events: List<CustomerEvent>) = scope.future { client.publish(events) }

    @JvmOverloads
    fun track(name: String, linkId: String, eventId: String? = null, properties: JsonObject? = null) =
        scope.future { client.track(name, linkId = linkId, eventId = eventId, properties = properties) }

    @JvmOverloads
    fun trackClick(name: String, clickId: String, eventId: String? = null, properties: JsonObject? = null) =
        scope.future { client.track(name, clickId = clickId, eventId = eventId, properties = properties) }

    override fun close() {
        scope.cancel()
        client.close()
    }
}

class AsyncDeepLinks internal constructor(private val deep: DeepLinks) : AsyncLinks(deep) {
    fun appAnalytics(application: Application, appId: String) = deep.appAnalytics(application, appId)
    fun recordAppEvents(batch: AppEventsRequest) = scope.future { deep.recordAppEvents(batch) }
    fun resolveKey(key: String) = scope.future { deep.resolveKey(key) }
    @JvmOverloads
    fun clickKey(key: String, context: ClickContext = ClickContext()) = scope.future { deep.clickKey(key, context) }
    fun deferred(attributionId: String) = scope.future { deep.deferred(Attribution(attributionId = attributionId)) }
    fun firstOpen(attributionId: String) = scope.future { deep.firstOpen(Attribution(attributionId = attributionId)) }
    fun firstOpenForLink(linkId: String) = scope.future { deep.firstOpen(link = LinkRef.id(linkId)) }
    fun install(attributionId: String) = scope.future {
        deep.firstOpen(Attribution(attributionId = attributionId), eventType = OpenType.INSTALL)
    }

    /** Read once after consent. An organic install returns null without an API call. */
    fun firstOpenFromPlay(context: Context): CompletableFuture<Response<FirstOpen>?> = scope.future {
        playAttribution(context)?.let { deep.firstOpen(it) }
    }

    /** For callers that have already read the Install Referrer service. */
    fun firstOpenFromReferrer(raw: String?): CompletableFuture<Response<FirstOpen>?> = scope.future {
        playAttributionFromReferrer(raw)?.let { deep.firstOpen(it) }
    }
}
