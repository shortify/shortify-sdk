package com.shortify.sdk

import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.*
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.*
import kotlinx.coroutines.test.*
import kotlinx.serialization.json.*
import kotlin.test.*

private class TestStorage : AppAnalyticsStorage {
    val files = mutableMapOf<String, String>()
    var reads = 0
    var fail = false
    var failDelete = false
    override suspend fun read(key: String): String? {
        reads++
        check(!fail)
        return files[key]
    }
    override suspend fun replace(key: String, value: String?) {
        check(!fail)
        if (value == null) check(!failDelete)
        if (value == null) files.remove(key) else files[key] = value
    }
    fun events() = Json.parseToJsonElement(files.values.single()).jsonObject["events"]?.jsonArray.orEmpty()
}

private class Scenario(val test: TestScope) : AutoCloseable {
    val storage = TestStorage()
    val issues = mutableListOf<AnalyticsIssue>()
    val batches = mutableListOf<AppEventsRequest>()
    var time = 1_797_000_000_000L
    val links = DeepLinks(Transport(Scope.APP, "pk_app_live_test", ShortifyConfig(environment = "test"), "ios") {
        HttpClient(MockEngine { error("unexpected traffic") }) { configureTransport() }
    })
    fun accepted(body: AppEventsRequest) = AppEventsReceipt(body.events.map { AcceptedOpen(it.sequence, "queued") })
    var reply: suspend (AppEventsRequest) -> AppEventsReceipt = { accepted(it) }
    fun controller() = AppAnalytics(links, "app_1", storage, "1.2.0", 17, { issues.add(it) }, { time },
        { batch -> batches.add(batch); reply(batch) },
        CoroutineScope(test.backgroundScope.coroutineContext + SupervisorJob(test.backgroundScope.coroutineContext[Job])))
    override fun close() = links.close()
}

class AppAnalyticsTest {
    @Test fun multipleClientsShareOneConsentDecision() = runTest {
        val disk = TestStorage()
        val calls = mutableListOf<Int>()
        fun client(key: String = "pk_app_live_test", environment: String = "test"): DeepLinks {
            val engine = MockEngine { req ->
                assertEquals("/v1/client/deep-links/app-events", req.url.encodedPath)
                val payload = Json.parseToJsonElement(req.body.toByteArray().decodeToString()).jsonObject
                val seq = payload.getValue("events").jsonArray.single().jsonObject.getValue("sequence").jsonPrimitive.int
                calls.add(seq)
                respond("""{"success":true,"requestId":"f","data":{"accepted":[{"sequence":$seq,"status":"queued"}]}}""",
                    HttpStatusCode.Accepted)
            }
            return DeepLinks(Transport(Scope.APP, key, ShortifyConfig(environment = environment), "android") {
                HttpClient(engine) { configureTransport() }
            })
        }
        val a = client()
        val b = client()
        try {
            val one = a.manualAppAnalytics("demo", disk)
            val two = b.manualAppAnalytics("demo", disk)
            assertSame(one, two)
            client("pk_app_live_other").use { other ->
                assertFailsWith<IllegalArgumentException> { other.manualAppAnalytics("demo", disk) }
            }
            client(environment = "live").use { live ->
                assertNotSame(one, live.manualAppAnalytics("demo", disk))
            }
            for (app in listOf(one, two)) {
                app.enable()
                app.foreground()
                app.flush()
            }
            assertEquals(listOf(1), calls)
            val id = assertNotNull(two.installationIdForErasure())
            assertTrue(one.disableAndClear())
            two.background()
            two.foreground()
            two.flush()
            assertEquals(listOf(1), calls)
            assertTrue(disk.files.isEmpty())
            assertNull(two.installationIdForErasure())
            two.enable()
            two.flush()
            assertNotEquals(id, assertNotNull(one.installationIdForErasure()))
            assertTrue(two.disableAndClear())
        } finally { a.close(); b.close() }
    }

    @Test fun automaticStartupLateGrantWithdrawalAndRecovery() = runTest {
        val f = Scenario(this)
        val app = f.controller()
        var attached = 0
        var callback: (Boolean) -> Unit = {}
        val owner = AutomaticAnalytics(f.links, app, backgroundScope) { changed ->
            attached++
            callback = changed
            changed(true)
            return@AutomaticAnalytics { attached-- }
        }
        val startup = AnalyticsOptions(true, Consent.UNKNOWN, InitialRun.FIRST_LAUNCH)
        owner.initialize(startup)
        owner.initialize(startup)
        yield()
        assertEquals(AnalyticsState.AWAITING_CONSENT, app.status.state)
        assertEquals(0, attached)
        assertEquals(0, f.storage.reads)
        assertTrue(owner.setConsent(Consent.GRANTED))
        assertTrue(owner.setConsent(Consent.GRANTED))
        callback(true)
        yield()
        app.flush()
        assertEquals(1, attached)
        assertEquals(InitialRun.FIRST_LAUNCH, f.batches.single().events.single().initialRun)
        assertEquals(AnalyticsStatus(AnalyticsState.ACCEPTED, 1), app.status)
        val old = app.installationIdForErasure()
        f.reply = { throw ShortifyException("app_analytics_disabled", "disabled", 403) }
        callback(false)
        callback(true)
        yield()
        app.flush()
        assertEquals(AnalyticsStatus(AnalyticsState.SERVER_DISABLED, 1), app.status)
        assertTrue(f.storage.events().isEmpty())
        f.reply = f::accepted
        assertTrue(owner.retry())
        assertEquals(AnalyticsStatus(AnalyticsState.ACCEPTED, 3), app.status)
        f.storage.failDelete = true
        assertFalse(owner.setConsent(Consent.DENIED))
        assertEquals(0, attached)
        assertEquals(AnalyticsStatus(AnalyticsState.CLEAR_FAILED), app.status)
        assertEquals("revoked", f.storage.files.values.single())
        assertFalse(owner.setConsent(Consent.GRANTED))
        val restarted = f.controller()
        restarted.enable()
        restarted.foreground()
        assertEquals(AnalyticsState.CLEAR_FAILED, restarted.status.state)
        f.storage.failDelete = false
        assertTrue(owner.setConsent(Consent.DENIED))
        callback(true)
        owner.initialize(startup)
        yield()
        app.flush()
        assertEquals(3, f.batches.size)
        assertTrue(f.storage.files.isEmpty())
        assertFalse(owner.retry())
        assertTrue(owner.setConsent(Consent.GRANTED))
        yield()
        app.flush()
        assertEquals(InitialRun.UNKNOWN, f.batches.last().events.single().initialRun)
        assertNotEquals(old, app.installationIdForErasure())
        owner.initialize(AnalyticsOptions(consent = Consent.DENIED))
        yield()
        assertEquals(AnalyticsStatus(AnalyticsState.DENIED), app.status)
        assertEquals(0, attached)
        assertTrue(f.storage.files.isEmpty())
        app.close()
        f.close()
    }

    @Test fun interruptedHttpCallDoesNotBlockFutureFlush() = runTest {
        val f = Scenario(this)
        val app = f.controller()
        f.reply = { throw CancellationException("HTTP exchange interrupted") }
        app.enable()
        app.foreground()
        app.flush()
        assertEquals(1, f.storage.events().size)
        f.time += 10000
        f.reply = f::accepted
        app.flush()
        assertEquals(2, f.batches.size)
        assertEquals(f.batches.first(), f.batches.last())
        assertTrue(f.storage.events().isEmpty())
        app.close()
        f.close()
    }

    @Test fun attachReopenRestartAndWithdraw() = runTest {
        val f = Scenario(this)
        val app = f.controller()
        app.foreground()
        app.flush()
        assertEquals(0, f.storage.reads)
        app.enable(InitialRun.EXISTING)
        app.enable()
        app.foreground()
        app.flush()
        val first = f.batches.single()
        assertEquals(InitialRun.EXISTING, first.events.single().initialRun)
        assertTrue(first.events.single().occurredAt.endsWith(".000Z"))
        app.background()
        app.foreground()
        app.flush()
        assertEquals(2, f.batches.last().events.single().sequence)
        assertNull(f.batches.last().events.single().initialRun)
        app.close()
        val next = f.controller()
        next.enable()
        assertEquals(1, f.storage.reads)
        next.foreground()
        next.flush()
        assertEquals(3, f.batches.last().events.single().sequence)
        assertEquals(first.installationId, f.batches.last().installationId)
        assertEquals(first.installationId, next.installationIdForErasure())
        assertTrue(next.disableAndClear())
        assertEquals(null, next.installationIdForErasure())
        next.foreground()
        assertTrue(f.storage.files.isEmpty())
        assertEquals(3, f.batches.size)
        assertEquals(listOf(AnalyticsIssue.CONFIGURATION), f.issues)
        next.close()
        f.close()
    }

    @Test fun queuedOfflineDropOnlyInvalidAndSplit() = runTest {
        val f = Scenario(this)
        val app = f.controller()
        app.enable(InitialRun.FIRST_LAUNCH)
        f.reply = { throw ShortifyException("rate_limited", "Try later", 429, retryAfter = 60) }
        repeat(4) {
            app.foreground()
            app.flush()
            app.background()
        }
        assertEquals(1, f.batches.size)
        assertEquals(4, f.storage.events().size)
        app.close()
        val next = f.controller()
        next.enable()
        next.foreground()
        next.flush()
        assertEquals(1, f.batches.size, "a restart must respect Retry-After")
        assertEquals(5, f.storage.events().size)
        f.time += 61000L
        f.reply = { body ->
            when (f.batches.size) {
                2 -> throw ShortifyException("sequence_conflict", "Conflict", 409,
                    details = Json.parseToJsonElement("""{"indexes":[1]}"""))
                3 -> throw ShortifyException("too_large", "Size", 413)
                else -> f.accepted(body)
            }
        }
        next.flush()
        assertEquals(listOf(listOf(1), (1..5).toList(), listOf(1, 3, 4, 5), listOf(1, 3), listOf(4, 5)),
            f.batches.map { batch -> batch.events.map { it.sequence } })
        assertEquals(f.batches.first().events.first(), f.batches.last { it.events.first().sequence == 1 }.events.first())
        next.disableAndClear()
        next.close()
        f.close()
    }

    @Test fun expiryCapAndWithdrawalDuringFlight() = runTest {
        val f = Scenario(this)
        val app = f.controller()
        app.enable()
        f.reply = { AppEventsReceipt(emptyList()) }
        app.foreground()
        app.flush()
        app.background()
        f.time += 86_400_100
        f.reply = { throw ShortifyException("app_analytics_limit", "Cap", 429, retryAfter = 60) }
        app.foreground()
        app.flush()
        assertEquals(2, f.batches.last().events.single().sequence)
        app.background()
        app.foreground()
        app.flush()
        assertEquals(2, f.batches.size)
        f.time += 61000
        val started = CompletableDeferred<Unit>()
        f.reply = { started.complete(Unit); awaitCancellation() }
        app.background()
        app.foreground()
        started.await()
        assertTrue(app.disableAndClear())
        assertTrue(f.storage.files.isEmpty())
        f.storage.fail = true
        app.enable()
        app.foreground()
        assertEquals(AnalyticsIssue.STORAGE, f.issues.last())
        assertEquals(3, f.batches.size)
        app.close()
        f.close()
    }
}
