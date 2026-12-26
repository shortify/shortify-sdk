package com.shortify.sdk

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

@Serializable
data class ResolvedLink(
    val linkId: String,
    val shortLink: String,
    val url: String,
    val domain: String,
    val key: String,
    val linkType: String,
    val deepLinkAppId: String?,
    val objects: JsonObject?,
)

@Serializable
data class Resolution(val link: ResolvedLink)

@Serializable
data class Click(
    val clickId: String,
    val attributionId: String,
    val sessionId: String,
    val installId: String?,
    val expiresAt: String,
    val eligible: Boolean,
    val deferredDeepLink: ResolvedLink?,
)

@Serializable
data class FirstOpen(val openId: String, val matched: Boolean, val deferredDeepLink: ResolvedLink?)

@Serializable
data class DeferredLink(val matched: Boolean, val deferredDeepLink: ResolvedLink?)

@Serializable
data class CustomerEvent(
    val name: String,
    val linkId: String? = null,
    val clickId: String? = null,
    val attributionId: String? = null,
    val eventId: String? = null,
    val properties: JsonObject? = null,
    val sessionId: String? = null,
    val installId: String? = null,
    val externalUserId: String? = null,
) {
    init {
        require(listOf(linkId, clickId, attributionId).any { !it.isNullOrBlank() }) { "An event needs link context" }
        require(properties == null || properties.size <= 50 && properties.values.all { it is JsonPrimitive && it !is kotlinx.serialization.json.JsonNull })
    }
}

@Serializable
data class AcceptedEvent(val eventId: String, val status: String)

@Serializable
data class EventReceipt(val accepted: List<AcceptedEvent>)

/** Use the most specific available identifier. Only the strongest supplied identifier is matched. */
@Serializable
data class Attribution(
    val attributionId: String? = null,
    val installReferrer: String? = null,
    val clickId: String? = null,
    val installId: String? = null,
    val sessionId: String? = null,
    val deviceId: String? = null,
) {
    init {
        require(listOf(attributionId, installReferrer, clickId, installId, sessionId, deviceId).any { !it.isNullOrBlank() })
    }
}

@Serializable
data class ClickContext(val sessionId: String? = null, val installId: String? = null, val deviceId: String? = null)

enum class OpenType(internal val value: String) { FIRST_OPEN("first_open"), INSTALL("install") }
