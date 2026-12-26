package com.shortify.example

import android.content.Intent
import android.net.Uri
import android.widget.Button
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import com.shortify.sdk.*
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class ContractTest {
    @Test
    fun previewUsesLocalMetadata() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        org.junit.Assume.assumeTrue(context.getString(R.string.app_key).endsWith("_replace_me"))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { screen ->
                assertTrue(screen.findViewById<Button>(R.id.resolve).performClick())
                assertEquals(screen.getString(R.string.product), screen.findViewById<TextView>(R.id.result).text)
            }
        }
    }

    @Test
    fun mobileContract() = runBlocking {
        val base = requireNotNull(InstrumentationRegistry.getArguments().getString("shortifyMockUrl"))
        val token = InstrumentationRegistry.getArguments().getString("shortifyPlayId")
        if (token != null) return@runBlocking verifyHandlers(base, token)
        val raw = "utm_source=shop&shortify_attribution_id=ab86f5c0-2bc2-4124-8ea8-1bb6744d46b5"
        assertNotNull(playAttributionFromReferrer(raw))
        assertEquals(playAttributionFromReferrer(raw), playAttributionFromReferrer(Uri.encode(raw)))
        assertNull(playAttributionFromReferrer("$raw&$raw"))
        assertNull(playAttributionFromReferrer("campaign=" + Uri.encode(raw)))
        assertNull(playAttributionFromReferrer("utm_source=organic"))
        assertNull(playAttributionFromReferrer("shortify_attribution_id=bad"))
        val config = ShortifyConfig(base, "test")
        val host = "go.example.com"
        val url = "https://$host/offer"
        val view = Intent(Intent.ACTION_VIEW, Uri.parse("$url?private=discard#private"))
        val properties = buildJsonObject { put("amount", 12.5); put("trial", false) }
        for (client in listOf(ShortLinks("pk_live_test", config), DeepLinks("pk_app_live_test", config))) {
            client.use {
                assertNull(it.handleIntent(Intent(Intent.ACTION_SEND, view.data), host))
                assertNull(it.handleIntent(Intent(Intent.ACTION_VIEW, Uri.parse("https://$host.evil.test/offer")), host))
                val link = requireNotNull(it.handleIntent(view, host))
                assertEquals("A1", link.objects?.get("sku")?.jsonPrimitive?.content)
                val click = it.click(LinkRef.id(link.linkId)).data
                val receipt = it.track("purchase", clickId = click.clickId, eventId = "sale-1", properties = properties)
                assertEquals("queued", receipt.data.accepted.single().status)
                if (it is DeepLinks) {
                    val ctx = Attribution(attributionId = click.attributionId)
                    assertEquals(link, it.firstOpen(ctx).data.deferredDeepLink)
                    assertFalse(it.deferred(ctx).data.matched)
                }
                for (id in listOf("limited", "broken", "redirect")) {
                    val ex = runCatching { it.resolve(LinkRef.id(id)) }.exceptionOrNull() as ShortifyException
                    when (id) {
                        "limited" -> assertEquals(7L, ex.retryAfter)
                        "broken" -> assertEquals("invalid_response", ex.code)
                        "redirect" -> assertEquals(307, ex.status)
                    }
                }
            }
        }
    }

    private suspend fun verifyHandlers(base: String, playId: String) {
        require(base.matches(Regex("""http://127\.0\.0\.1:\d+""")))
        val config = ShortifyConfig(base)
        val incoming = Intent(Intent.ACTION_VIEW, Uri.parse("https://go.example.com/offer?private=discard"))
        DeepLinks("pk_app_live_fixture", config).use { app ->
            val link = requireNotNull(app.handleIntent(incoming, "go.example.com"))
            assertEquals(JsonPrimitive("tea"), link.objects?.get("sku"))
            val token = requireNotNull(playAttributionFromReferrer("utm_source=shop&shortify_attribution_id=$playId"))
            assertEquals(link, app.firstOpen(token).data.deferredDeepLink)
            assertFalse(app.deferred(token).data.matched)
            val click = app.click(LinkRef.id(link.linkId)).data
            assertTrue("Android click should be eligible", click.eligible)
            assertEquals("queued", app.track("opened", clickId = click.clickId, eventId = "android-open").data.accepted.single().status)
        }
    }
}
