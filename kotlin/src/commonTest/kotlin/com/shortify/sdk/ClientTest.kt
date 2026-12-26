package com.shortify.sdk

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*
import kotlin.test.*

class ClientTest {
    @Test
    fun checksHostAndSchemeWithoutSendingVisitorData() {
        val expected = "https://go.example.com/offer"
        assertEquals(expected, incomingLink("https://Go.Example.com:443/offer?session=one#private", "go.example.com"))
        for (url in listOf("http://go.example.com/", "https://go.example.com.other/",
            "https://user@go.example.com/", "https://go.example.com:8443/", "app://go.example.com/",
            "https://go.example.com\\@elsewhere.test", "https://go.example.com/%2e%2e/\\test")) {
            assertNull(incomingLink(url, "go.example.com"))
        }
    }

    @Test
    fun rejectsWrongKeysAndOrphanEvents() {
        assertFailsWith<IllegalArgumentException> { DeepLinks("sk_live_test") }
        assertFailsWith<IllegalArgumentException> { DeepLinks("pk_app_live_") }
        assertFailsWith<IllegalArgumentException> { ShortLinks("pk_live_") }
        assertFailsWith<IllegalArgumentException> { ShortLinks("pk_app_live_test") }
        assertFailsWith<IllegalArgumentException> { ShortifyConfig("http://insecure.test") }
        assertFailsWith<IllegalArgumentException> { Attribution() }
        assertFailsWith<IllegalArgumentException> { CustomerEvent("purchase") }
        assertNull(playAttributionId("bad-id"))
        val id = "ab86f5c0-2bc2-4124-8ea8-1bb6744d46b5"
        assertEquals(id, playAttributionId(id)?.attributionId)
    }

    @Test
    fun neverUsesServerCredentialsOrChangesTheReferrer() = runTest {
        val engine = MockEngine { request ->
            assertEquals("pk_app_live_test", request.headers["api-key"])
            assertEquals("android", request.headers["x-shortify-platform"])
            assertEquals("/v1/client/deep-links/deferred", request.url.encodedPath)
            val fields = Json.parseToJsonElement(request.body.toByteArray().decodeToString()).jsonObject
            assertEquals("x=a%26b", fields.getValue("installReferrer").jsonPrimitive.content)
            respond("""{"success":true,"requestId":"r","data":{"matched":false,"deferredDeepLink":null}}""", HttpStatusCode.OK)
        }
        DeepLinks(Transport(Scope.APP, "pk_app_live_test", ShortifyConfig(), "android") {
            HttpClient(engine) { configureTransport() }
        }).use { api ->
            assertFalse(api.deferred(Attribution(installReferrer = "x=a%26b")).data.matched)
            assertFailsWith<IllegalArgumentException> { api.publish(emptyList()) }
            assertFailsWith<IllegalArgumentException> { api.publish(List(51) { CustomerEvent("open", "link_1") }) }
        }
    }
}
