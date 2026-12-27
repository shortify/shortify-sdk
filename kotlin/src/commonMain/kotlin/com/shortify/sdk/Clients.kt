package com.shortify.sdk

import kotlinx.serialization.json.*
import kotlin.concurrent.atomics.AtomicReference
import kotlin.concurrent.atomics.ExperimentalAtomicApi

/** A stored ID, a complete HTTPS URL or an exact domain and key pair. */
class LinkRef private constructor(internal val body: JsonObject) {
    companion object {
        fun id(linkId: String) = LinkRef(buildJsonObject { put("linkId", linkId) })
        fun url(shortLink: String) = LinkRef(buildJsonObject { put("shortLink", shortLink) })
        fun path(domain: String, key: String) = LinkRef(buildJsonObject {
            put("domain", domain)
            put("key", key)
        })

        internal fun key(key: String) = LinkRef(buildJsonObject { put("key", key) })
    }
}

/** Check an untrusted OS handoff before sending it. Keep browser parameters private. */
fun incomingLink(url: String, host: String): String? {
    val match = Regex("""https://([a-z0-9.-]+)(?::443)?(/[^?#\s\\]*)?(?:[?#].*)?""", RegexOption.IGNORE_CASE)
        .matchEntire(url) ?: return null
    if (!match.groupValues[1].equals(host, ignoreCase = true)) return null
    return "https://" + host.lowercase() + match.groupValues[2].ifEmpty { "/" }
}

abstract class LinkClient internal constructor(internal val http: Transport) : AutoCloseable {

    suspend fun resolve(link: LinkRef): Response<Resolution> = http.call("resolve", link.body)

    suspend fun resolve(shortLink: String) = resolve(LinkRef.url(shortLink))

    /** Returns null without a request if the host or scheme is unexpected. Never launches a destination. */
    suspend fun handleLink(url: String, host: String): ResolvedLink? =
        incomingLink(url, host)?.let { resolve(it).data.link }

    suspend fun click(link: LinkRef, context: ClickContext = ClickContext()): Response<Click> =
        http.call("click", JsonObject(link.body + wireJson.encodeToJsonElement(context).jsonObject))

    suspend fun click(shortLink: String, context: ClickContext = ClickContext()) = click(LinkRef.url(shortLink), context)

    suspend fun publish(events: List<CustomerEvent>) = http.publish(events)

    suspend fun track(
        name: String,
        linkId: String? = null,
        clickId: String? = null,
        attributionId: String? = null,
        eventId: String? = null,
        properties: JsonObject? = null,
    ) = publish(listOf(CustomerEvent(name, linkId, clickId, attributionId, eventId, properties)))

    override fun close() = http.close()
}

class ShortLinks internal constructor(http: Transport) : LinkClient(http) {
    constructor(clientKey: String, config: ShortifyConfig = ShortifyConfig()) :
        this(Transport(Scope.SHORT, clientKey, config))
}

@OptIn(ExperimentalAtomicApi::class)
class DeepLinks internal constructor(http: Transport) : LinkClient(http) {
    constructor(appKey: String, config: ShortifyConfig = ShortifyConfig()) :
        this(Transport(Scope.APP, appKey, config))

    private val analytics = AtomicReference<Pair<String, AutoCloseable>?>(null)

    internal inline fun <reified T : AutoCloseable> controller(id: String, create: () -> T): T {
        if (analytics.load() == null) {
            val candidate = create()
            if (!analytics.compareAndSet(null, id to candidate)) candidate.close()
        }
        val (bound, value) = checkNotNull(analytics.load())
        require(bound == id && value is T) { "Use one analytics mode and app per DeepLinks client" }
        return value
    }

    /** No observer or storage access until the host enables measurement. */
    fun manualAppAnalytics(
        appId: String, storage: AppAnalyticsStorage, appVersion: String? = null, osMajor: Int? = null,
        onIssue: (AnalyticsIssue) -> Unit = {},
    ) = controller(appId) { AppAnalytics(this, appId, storage, appVersion, osMajor, onIssue) }

    suspend fun recordAppEvents(batch: AppEventsRequest): Response<AppEventsReceipt> {
        require(batch.events.size in 1..50)
        return http.call("app-events", buildJsonObject {
            put("schemaVersion", 1)
            put("appId", batch.appId)
            put("installationId", batch.installationId)
            put("events", JsonArray(batch.events.map { event ->
                JsonObject(wireJson.encodeToJsonElement(event).jsonObject + ("type" to JsonPrimitive("app_open")))
            }))
        }, expectedStatus = 202)
    }

    override fun close() {
        analytics.exchange(null)?.second?.close()
        super.close()
    }

    suspend fun resolveKey(key: String) = resolve(LinkRef.key(key))

    suspend fun clickKey(key: String, context: ClickContext = ClickContext()) = click(LinkRef.key(key), context)

    /** Lookup consumes a match. Use firstOpen instead when also recording a conversion. */
    suspend fun deferred(attribution: Attribution): Response<DeferredLink> =
        http.call("deferred", wireJson.encodeToJsonElement(attribution).jsonObject)

    suspend fun firstOpen(
        attribution: Attribution? = null,
        link: LinkRef? = null,
        eventType: OpenType = OpenType.FIRST_OPEN,
        externalUserId: String? = null,
    ): Response<FirstOpen> {
        require(attribution != null || link != null) { "Provide attribution or an explicit link" }
        return http.call("first-open", buildJsonObject {
            if (attribution != null) wireJson.encodeToJsonElement(attribution).jsonObject.forEach { (k, v) -> put(k, v) }
            link?.body?.forEach { (k, v) -> put(k, v) }
            put("eventType", eventType.value)
            if (externalUserId != null) put("externalUserId", externalUserId)
        })
    }
}
