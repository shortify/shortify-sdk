package com.shortify.sdk

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import kotlin.test.*

class ContractTest {
    @Test
    fun httpContract() = runBlocking {
        val baseUrl = System.getenv("SHORTIFY_MOCK_URL") ?: return@runBlocking
        val config = ShortifyConfig(baseUrl, "test")
        val properties = buildJsonObject { put("amount", 12.5); put("trial", false) }
        val url = "https://go.example.com/offer"

        ShortifyServer("sk_live_test", config).use { api ->
            assertFailsWith<IllegalArgumentException> { api.links.get("../bad") }
            val page = api.links.list(limit = 2, search = "A + B/東京", archived = false)
            assertEquals("req_1", page.requestId)
            assertEquals(url, page.data.first().shortLink)
            val cursor = assertNotNull(page.pagination?.nextCursor)
            assertTrue(api.links.list(2, cursor, "A + B/東京", archived = false).data.isEmpty())
            api.links.create("https://example.com/item", "go.example.com", idempotencyKey = "create-1")
            api.deepLinks.create("app_1", "offer", buildJsonObject { put("sku", "A1") }, idempotencyKey = "create-2")
            assertEquals("deep_1", api.deepLinks.list().data.single().id)
            for ((group, id) in listOf(api.links to "link_1", api.deepLinks to "deep_1")) {
                assertEquals(id, group.get(id).data.id)
                assertNull(group.update(id, buildJsonObject { put("comments", JsonNull) }).data.comments)
                assertTrue(group.delete(id).data.deleted)
            }
            api.domains.list()
            assertTrue(api.domains.get("dom_1").data.verified)
            assertEquals(9L, api.analytics.link("link_1", "30d", "bots").data.summary.totalClicks)
            assertTrue(api.analytics.app("app_1").data.topLinks!!.isEmpty())
            assertEquals("purchase", api.analytics.events("customer_event").data.single().sdkEventName)
            val event = CustomerEvent("purchase", linkId = "link_1", eventId = "sale-1", properties = properties)
            assertEquals("duplicate", api.publish(listOf(event, event)).data.accepted.last().status)
            val error = assertFailsWith<ShortifyException> { api.links.get("limited") }
            assertEquals("rate_limited", error.code)
            assertEquals(429, error.status)
            assertEquals(7L, error.retryAfter)
            assertEquals("req_1", error.requestId)
            assertEquals(307, assertFailsWith<ShortifyException> { api.links.get("redirect") }.status)
            assertEquals("invalid_response", assertFailsWith<ShortifyException> { api.links.get("broken") }.code)
        }

        for (platform in listOf("android", "ios")) {
            val deep = DeepLinks(Transport(Scope.APP, "pk_app_live_test", config, platform))
            val short = ShortLinks(Transport(Scope.SHORT, "pk_live_test", config, platform))
            for (client in listOf(short, deep)) client.use {
                val link = assertNotNull(it.handleLink("$url?private=1", "go.example.com"))
                assertEquals("A1", link.objects!!["sku"]?.jsonPrimitive?.content)
                val click = it.click(LinkRef.id(link.linkId)).data
                it.track("purchase", clickId = click.clickId, eventId = "sale-1", properties = properties)
                if (it is DeepLinks) {
                    val ctx = Attribution(attributionId = click.attributionId)
                    assertEquals(link, it.firstOpen(ctx).data.deferredDeepLink)
                    val opens = AppEventsRequest("app_1", "d184a1c1-44c6-4fa9-b780-27c9820cc28f",
                        listOf(AppOpen(1, "2026-12-01T10:00:00.000Z", InitialRun.UNKNOWN)))
                    assertEquals("queued", it.recordAppEvents(opens).data.accepted.single().status)
                    assertFalse(it.deferred(ctx).data.matched)
                }
            }
        }
    }
}
