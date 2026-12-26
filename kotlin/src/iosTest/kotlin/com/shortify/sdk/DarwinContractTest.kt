package com.shortify.sdk

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import platform.Foundation.NSProcessInfo
import kotlin.test.*

class DarwinContractTest {
    private suspend fun verifyHandlers(base: String) {
        require(base.matches(Regex("""http://127\.0\.0\.1:\d+""")))
        DeepLinks("pk_app_live_fixture", ShortifyConfig(base)).use { app ->
            val link = assertNotNull(app.handleLink("https://go.example.com/offer?private=discard", "go.example.com"))
            assertEquals(JsonPrimitive("tea"), link.objects?.get("sku"))
            val click = app.click(LinkRef.id(link.linkId)).data
            assertTrue(click.eligible)
            val ctx = Attribution(attributionId = click.attributionId)
            assertEquals(link, app.firstOpen(ctx).data.deferredDeepLink)
            assertFalse(app.deferred(ctx).data.matched)
            val receipt = app.track("opened", clickId = click.clickId, eventId = "ios-kotlin-open")
            assertEquals("queued", receipt.data.accepted.single().status)
        }
    }

    @Test
    fun httpContract() {
        val api = NSProcessInfo.processInfo.environment["SHORTIFY_TEST_API"] as? String
        if (api != null) return runBlocking { verifyHandlers(api) }
        val base = NSProcessInfo.processInfo.environment["SHORTIFY_MOCK_URL"] as? String ?: return
        runBlocking {
            val config = ShortifyConfig(base, "test")
            val properties = buildJsonObject { put("amount", 12.5); put("trial", false) }
            for (client in listOf(ShortLinks("pk_live_test", config), DeepLinks("pk_app_live_test", config))) {
                client.use {
                    val link = assertNotNull(it.handleLink("https://go.example.com/offer?private=1", "go.example.com"))
                    assertEquals("A1", link.objects!!["sku"]?.jsonPrimitive?.content)
                    val click = it.click(LinkRef.id(link.linkId)).data
                    val receipt = it.track("purchase", clickId = click.clickId, eventId = "sale-1", properties = properties)
                    assertEquals("queued", receipt.data.accepted.single().status)
                    if (it is DeepLinks) {
                        val ctx = Attribution(attributionId = click.attributionId)
                        assertEquals(link, it.firstOpen(ctx).data.deferredDeepLink)
                        assertFalse(it.deferred(ctx).data.matched)
                    }
                    val error = assertFailsWith<ShortifyException> { it.resolve(LinkRef.id("limited")) }
                    assertEquals(429, error.status)
                    assertEquals(7L, error.retryAfter)
                    assertEquals("invalid_response", assertFailsWith<ShortifyException> { it.resolve(LinkRef.id("broken")) }.code)
                    assertEquals(307, assertFailsWith<ShortifyException> { it.resolve(LinkRef.id("redirect")) }.status)
                }
            }
        }
    }
}
