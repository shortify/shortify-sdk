package com.shortify.sdk

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import platform.Foundation.NSProcessInfo
import kotlin.test.*

class DarwinContractTest {
    @Test
    fun savedGrantBeforeUIKitLaunch() {
        // Like a SwiftUI App initializer, the unhosted runner has no UIApplication yet.
        // Consent alone must not imply visibility, create an installation or contact the API.
        fun start() = Shortify.initialize(
            "unhosted", "pk_app_live_fixture", ShortifyConfig("http://127.0.0.1:1", "test"),
            AnalyticsOptions(autoTrackOpens = true, consent = Consent.GRANTED),
        )
        start().use { sdk ->
            assertSame(sdk, start())
            assertEquals(AnalyticsState.WAITING_FOR_FOREGROUND, sdk.status.state)
            assertNull(sdk.status.lastAcceptedSequence)
            runBlocking { assertNull(sdk.installationIdForErasure()) }
        }
    }

    @Test
    fun privateStorage() = runBlocking {
        val storage = IosAnalyticsStorage()
        val key = "shortify-test-" + kotlin.uuid.Uuid.random()
        assertNull(storage.read(key))
        storage.replace(key, "first")
        assertEquals("first", storage.read(key))
        storage.replace(key, "replacement")
        assertEquals("replacement", storage.read(key))
        storage.replace(key, null)
        assertNull(storage.read(key))
        val prefix = "opens-v1|https|$key.example.test|443|${"a".repeat(128)}|ios|"
        storage.replace(prefix + "test", "pending")
        assertEquals("pending", storage.read(prefix + "test"))
        assertNull(storage.read(prefix + "live"))
        storage.replace(prefix + "test", null)
        assertNull(storage.read(prefix + "test"))
    }

    private suspend fun verifyHandlers(base: String) {
        require(base.matches(Regex("""http://127\.0\.0\.1:\d+""")))
        DeepLinks("pk_app_live_fixture", ShortifyConfig(base)).use { app ->
            val link = assertNotNull(app.handleLink("https://go.example.com/offer?private=discard", "go.example.com"))
            assertEquals(JsonPrimitive("tea"), link.objects?.get("sku"))
            val click = app.click(LinkRef.id(link.linkId)).data
            assertTrue(click.eligible)
            val ctx = Attribution(attributionId = click.attributionId)
            val analytics = app.appAnalytics("app_1")
            analytics.enable(InitialRun.FIRST_LAUNCH)
            analytics.foreground()
            analytics.flush()
            assertTrue(analytics.disableAndClear())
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
                        val opens = AppEventsRequest("app_1", "d184a1c1-44c6-4fa9-b780-27c9820cc28f",
                            listOf(AppOpen(1, "2026-12-01T10:00:00.000Z", InitialRun.UNKNOWN)))
                        assertEquals("queued", it.recordAppEvents(opens).data.accepted.single().status)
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
