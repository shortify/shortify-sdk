package com.shortify.sdk

import io.ktor.http.HttpMethod
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

/** Trusted JVM code only. There is no server entry point in the Android or iOS artifacts. */
class ShortifyServer(key: String, config: ShortifyConfig = ShortifyConfig()) : AutoCloseable {
    private val http = Transport(Scope.SERVER, key, config)
    val links = Links(http)
    val deepLinks = AppLinks(http)
    val domains = Domains(http)
    val analytics = Analytics(http)

    suspend fun publish(events: List<CustomerEvent>) = http.publish(events)
    suspend fun track(event: CustomerEvent) = publish(listOf(event))
    override fun close() = http.close()
}

private fun id(value: String): String {
    require(value.matches(Regex("[A-Za-z0-9_-]+"))) { "Invalid resource ID" }
    return value
}

private fun query(vararg pairs: Pair<String, Any?>) =
    pairs.mapNotNull { (k, v) -> v?.let { k to it.toString() } }.toMap()

abstract class LinkCollection internal constructor(internal val http: Transport, internal val path: String) {
    suspend fun list(
        limit: Int? = null, cursor: String? = null, search: String? = null, tag: String? = null,
        domain: String? = null, archived: Boolean? = null, sort: String? = null,
    ): Response<List<Link>> = http.call(path, query = query(
        "limit" to limit, "cursor" to cursor, "search" to search, "tag" to tag,
        "domain" to domain, "archived" to archived, "sort" to sort,
    ))

    suspend fun get(linkId: String): Response<Link> = http.call("$path/${id(linkId)}")

    /** Pass JsonNull to clear nullable fields. Absent fields are unchanged. */
    suspend fun update(linkId: String, patch: JsonObject): Response<Link> =
        http.call("$path/${id(linkId)}", patch, HttpMethod.Patch)

    /** Permanently delete a link. */
    suspend fun delete(linkId: String): Response<DeleteResult> =
        http.call("$path/${id(linkId)}", method = HttpMethod.Delete)
}

class Links internal constructor(http: Transport) : LinkCollection(http, "links") {
    suspend fun create(
        url: String, domain: String, key: String? = null, title: String? = null,
        objects: JsonObject? = null, fields: JsonObject? = null, idempotencyKey: String? = null,
    ): Response<Link> = http.call(path, buildJsonObject {
        fields?.forEach { (k, v) -> put(k, v) }
        put("url", url)
        put("domain", domain)
        key?.let { put("key", it) }
        title?.let { put("title", it) }
        objects?.let { put("objects", it) }
    }, idempotencyKey = idempotencyKey)
}

class AppLinks internal constructor(http: Transport) : LinkCollection(http, "deep-links") {
    suspend fun create(
        appId: String, key: String, objects: JsonObject? = null, url: String? = null,
        title: String? = null, fields: JsonObject? = null, idempotencyKey: String? = null,
    ): Response<Link> = http.call(path, buildJsonObject {
        fields?.forEach { (k, v) -> put(k, v) }
        put("appId", appId)
        put("key", key)
        url?.let { put("url", it) }
        title?.let { put("title", it) }
        objects?.let { put("objects", it) }
    }, idempotencyKey = idempotencyKey)
}

class Domains internal constructor(private val http: Transport) {
    suspend fun list(
        limit: Int? = null, cursor: String? = null, search: String? = null,
        domain: String? = null, archived: Boolean? = null, sort: String? = null,
    ): Response<List<Domain>> = http.call("domains", query = query(
        "limit" to limit, "cursor" to cursor, "search" to search, "domain" to domain,
        "archived" to archived, "sort" to sort,
    ))

    suspend fun get(domainId: String): Response<Domain> = http.call("domains/${id(domainId)}")
}

class Analytics internal constructor(private val http: Transport) {
    suspend fun link(linkId: String, range: String? = null, traffic: String? = null): Response<Report> =
        http.call("analytics/links/${id(linkId)}", query = query("range" to range, "traffic" to traffic))

    suspend fun app(appId: String, range: String? = null, traffic: String? = null): Response<Report> =
        http.call("analytics/deep-link-apps/${id(appId)}", query = query("range" to range, "traffic" to traffic))

    suspend fun events(
        eventType: String? = null, range: String? = null, limit: Int? = null, cursor: String? = null,
    ): Response<List<RawEvent>> = http.call("analytics/events", query = query(
        "eventType" to eventType, "range" to range, "limit" to limit, "cursor" to cursor,
    ))
}

@Serializable
data class DeleteResult(val id: String, val deleted: Boolean, val alreadyDeleted: Boolean)

@Serializable
data class Link(
    val id: String, val title: String, val url: String, val domain: String, val key: String,
    val shortLink: String, val linkType: String, val deepLinkAppId: String?, val objects: JsonObject?,
    val comments: String?, val tracking: JsonObject?, val tags: List<JsonObject>, val socialPreview: JsonObject?,
    val desktopOverrideUrl: String?, val androidOverrideUrl: String?, val iosOverrideUrl: String?,
    val archived: Boolean, val passwordProtected: Boolean, val createdAt: String, val updatedAt: String,
    val expiresAt: String?, val expiredUrl: String?, val clicks: Long, val botClicks: Long,
    val lastClicked: String?, val lastBotClickedAt: String?,
)

@Serializable
data class Domain(
    val id: String, val domain: String, val verified: Boolean, val primary: Boolean, val archived: Boolean,
    val createdAt: String, val updatedAt: String, val dnsStatus: String, val tlsStatus: String,
    val routingProvider: String, val certificateExpiresAt: String?, val lastCheckedAt: String?,
    val provisioningError: String?, val placeholder: String?, val expiredUrl: String?, val notFoundUrl: String?,
)

@Serializable
data class Summary(
    val humanClicks: Long, val uniqueVisitors: Long, val botClicks: Long, val totalClicks: Long,
    val lastActivityAt: String?, val launchViewImpressions: Long, val launchViewAutoOpenAttempts: Long,
    val launchViewPrimaryClicks: Long, val launchViewSecondaryClicks: Long,
)

@Serializable
data class Report(
    val summary: Summary, val customerEvents: List<JsonObject>, val timeseries: List<JsonObject>,
    val recentEvents: List<JsonObject>, val launchViewMetrics: JsonObject, val deviceBreakdown: List<JsonObject>,
    val browserBreakdown: List<JsonObject>, val osBreakdown: List<JsonObject>, val geoBreakdown: List<JsonObject>,
    val geoCountryBreakdown: List<JsonObject>, val geoRegionBreakdown: List<JsonObject>,
    val geoCityBreakdown: List<JsonObject>, val geoCountryCityBreakdown: List<JsonObject>,
    val referrerBreakdown: List<JsonObject>, val campaignBreakdown: List<JsonObject>,
    val destinationBreakdown: List<JsonObject>, val topLinks: List<JsonObject>? = null,
)

@Serializable
data class RawEvent(
    val eventId: String, val projectId: String, val linkId: String, val domain: String, val linkKey: String,
    val linkType: String, val deepLinkAppId: String, val occurredAt: String, val eventType: String,
    val responseKind: String, val isBot: Boolean, val country: String, val region: String, val city: String,
    val platform: String, val sdkEventName: String, val sdkEventId: String, val sessionId: String,
    val clickId: String, val attributionId: String, val installId: String, val externalUserHash: String,
    val customerEventProperties: Map<String, String>,
)
