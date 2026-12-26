package com.shortify.sdk

import kotlinx.serialization.json.*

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

class DeepLinks internal constructor(http: Transport) : LinkClient(http) {
    constructor(appKey: String, config: ShortifyConfig = ShortifyConfig()) :
        this(Transport(Scope.APP, appKey, config))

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
