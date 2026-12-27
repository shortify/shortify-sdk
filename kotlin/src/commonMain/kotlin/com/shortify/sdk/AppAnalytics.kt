package com.shortify.sdk

import kotlin.random.Random
import kotlin.time.Clock
import kotlin.time.Instant
import kotlin.uuid.Uuid
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable
enum class InitialRun {
    @SerialName("first_launch") FIRST_LAUNCH,
    @SerialName("existing") EXISTING,
    @SerialName("unknown") UNKNOWN,
}

@Serializable
data class AppOpen(
    val sequence: Int,
    val occurredAt: String,
    val initialRun: InitialRun? = null,
    val appVersion: String? = null,
    val osMajor: Int? = null,
)

data class AppEventsRequest(val appId: String, val installationId: String, val events: List<AppOpen>)
@Serializable data class AcceptedOpen(val sequence: Int, val status: String)
@Serializable data class AppEventsReceipt(val accepted: List<AcceptedOpen>)

enum class Consent { UNKNOWN, GRANTED, DENIED }
data class AnalyticsOptions(
    val autoTrackOpens: Boolean = false,
    val consent: Consent = Consent.UNKNOWN,
    val initialRun: InitialRun = InitialRun.UNKNOWN,
)

enum class AnalyticsIssue { STORAGE, DROPPED, PAUSED, CONFIGURATION }
enum class AnalyticsState {
    OFF, AWAITING_CONSENT, DENIED, WAITING_FOR_FOREGROUND, QUEUED, ACCEPTED, RETRYING,
    LIMITED, SERVER_DISABLED, INVALID_CREDENTIALS, PAUSED, STORAGE_ERROR, CLEAR_FAILED,
}

data class AnalyticsStatus(val state: AnalyticsState, val lastAcceptedSequence: Int? = null)

/** Single-writer, app-private, no-backup storage. Throw on any I/O failure. */
interface AppAnalyticsStorage {
    suspend fun read(key: String): String?
    /** Atomically replace the value. Null deletes it. */
    suspend fun replace(key: String, value: String?)
}

@Serializable
private data class OpenState(
    val id: String, var sequence: Int = 0, var until: Long = 0,
    var retryAt: Long = 0,
    val events: MutableList<AppOpen> = mutableListOf(),
)

internal fun utcMillis(ms: Long): String {
    val stamp = Instant.fromEpochMilliseconds(ms).toString()
    return stamp.substringBefore('.').removeSuffix("Z") + "." + (ms % 1000).toString().padStart(3, '0') + "Z"
}

private val versionLabel = Regex("[A-Za-z0-9._+-]{1,32}")
private val uuidV4 = Regex("[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-4[a-fA-F0-9]{3}-[89aAbB][a-fA-F0-9]{3}-[a-fA-F0-9]{12}")

/**
 * Keep one controller for the process. Foreground and background are aggregate
 * app visibility transitions. Do not count inactive, focus or deep-link callbacks.
 * The lock protects the durable state, never an HTTP request.
 */
class AppAnalytics internal constructor(
    links: DeepLinks,
    private val appId: String,
    private val storage: AppAnalyticsStorage,
    appVersion: String?,
    osMajor: Int?,
    private val onIssue: (AnalyticsIssue) -> Unit = {},
    private val now: () -> Long = { Clock.System.now().toEpochMilliseconds() },
    private val send: suspend (AppEventsRequest) -> AppEventsReceipt = { links.recordAppEvents(it).data },
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) : AutoCloseable {
    private val updates = MutableStateFlow(AnalyticsStatus(AnalyticsState.OFF))
    internal val changes = updates.asStateFlow()
    val status get() = updates.value
    private fun report(state: AnalyticsState, sequence: Int? = status.lastAcceptedSequence) {
        updates.value = AnalyticsStatus(state, sequence)
    }
    private var mustClear = false
    private val namespace = links.http.analyticsKey(appId)
    private val ttl = (if (namespace.second) 1 else 7) * 86_400_000L
    private val version = appVersion?.takeIf(versionLabel::matches)
    private val os = osMajor?.takeIf { it in 1..999 }
    private val lock = Mutex()
    private var state: OpenState? = null
    private var initial = InitialRun.UNKNOWN
    private var visible = false
    private var enabled = false
    private var writer: Job? = null
    private var timer: Job? = null
    private var failures = 0
    private var batchSize = 50

    private fun issue(kind: AnalyticsIssue) { try { onIssue(kind) } catch (_: Exception) { /* Host callback */ } }
    internal fun conflictingHistory() = issue(AnalyticsIssue.CONFIGURATION)

    private fun pause() {
        enabled = false
        writer?.cancel()
        writer = null
        timer?.cancel()
        timer = null
        failures = 0
        batchSize = 50
        state = null
    }

    private suspend inline fun guarded(crossinline block: suspend () -> Unit) {
        lock.withLock {
            if (!scope.isActive) return
            try { block() }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) {
                pause()
                report(if (mustClear) AnalyticsState.CLEAR_FAILED else AnalyticsState.STORAGE_ERROR)
                issue(AnalyticsIssue.STORAGE)
            }
        }
    }

    suspend fun enable(initialRun: InitialRun = InitialRun.UNKNOWN) = guarded {
        if (mustClear) return@guarded
        if (enabled && initial != initialRun) issue(AnalyticsIssue.CONFIGURATION)
        if (!enabled) {
            enabled = true
            report(AnalyticsState.WAITING_FOR_FOREGROUND)
            initial = initialRun
            if (visible) record()
        }
    }

    /** Unknown permission stops delivery without reading or erasing the queue. */
    suspend fun suspendCollection() = guarded {
        visible = false
        pause()
        if (!mustClear) report(AnalyticsState.AWAITING_CONSENT)
    }

    suspend fun foreground() = guarded {
        if (!visible) {
            visible = true
            if (enabled) record()
        }
    }

    suspend fun background() = guarded {
        visible = false
        timer?.cancel()
    }

    /** For a user-requested erasure before clearing. Never loads or creates an ID. */
    suspend fun installationIdForErasure(): String? = lock.withLock {
        if (enabled && scope.isActive) state?.id else null
    }

    /** Wipes the local ID and queue even when the current process never enabled collection. */
    suspend fun disableAndClear(): Boolean = withContext(NonCancellable) {
        lock.withLock {
            if (!scope.isActive) return@withLock false
            visible = false
            pause()
            mustClear = true
            try {
                storage.replace(namespace.first, null)
                mustClear = false
                report(AnalyticsState.DENIED, null)
                true
            } catch (_: Exception) {
                // Best effort if deletion alone is unavailable. Never reload the old identity.
                try { storage.replace(namespace.first, "revoked") } catch (_: Exception) { /* persist host denial */ }
                report(AnalyticsState.CLEAR_FAILED, null)
                issue(AnalyticsIssue.STORAGE)
                false
            }
        }
    }

    /** Stop retries and in-flight requests. Preserves an authorized offline queue. */
    internal var release: () -> Unit = {}
    override fun close() {
        // Drain any pending file operation before permitting a replacement owner.
        scope.launch(start = CoroutineStart.UNDISPATCHED) { closeAndRelease() }
    }

    internal suspend fun closeAndRelease(): Boolean = lock.withLock {
        if (mustClear) return@withLock false
        if (scope.isActive) {
            pause()
            report(AnalyticsState.OFF, null)
            scope.cancel()
            release()
        }
        true
    }

    private suspend fun load(): OpenState {
        val raw = storage.read(namespace.first) ?: return OpenState(Uuid.random().toString())
        if (raw == "revoked") { mustClear = true; error("Retry clearing app analytics") }
        require(raw.length <= 131072)
        val s = Json.decodeFromString<OpenState>(raw)
        require(uuidV4.matches(s.id) && s.sequence > 0 && s.events.size <= 200)
        var previous = 0
        for (event in s.events) {
            require(event.sequence > previous && event.sequence <= s.sequence)
            require((event.sequence == 1) == (event.initialRun != null))
            require(event.appVersion?.let(versionLabel::matches) != false)
            require(event.osMajor == null || event.osMajor in 1..999)
            require(utcMillis(Instant.parse(event.occurredAt).toEpochMilliseconds()) == event.occurredAt)
            previous = event.sequence
        }
        return s
    }

    private suspend fun save(data: OpenState) {
        val value = Json.encodeToString(data)
        require(value.length <= 131072)
        storage.replace(namespace.first, value)
    }

    private fun prune(data: OpenState): Boolean {
        val oldest = now() - ttl
        val changed = data.events.removeAll { Instant.parse(it.occurredAt).toEpochMilliseconds() <= oldest }
        if (changed) issue(AnalyticsIssue.DROPPED)
        return changed
    }

    private suspend fun record() {
        val data = state ?: load().also { state = it }
        val time = now()
        if (time < data.until) { report(AnalyticsState.LIMITED); return }
        prune(data)
        if (data.events.size == 200) {
            data.events.removeAt(if (data.events.first().sequence == 1) 1 else 0)
            issue(AnalyticsIssue.DROPPED)
        }
        require(data.sequence < Int.MAX_VALUE)
        val sequence = ++data.sequence
        data.events.add(AppOpen(sequence, utcMillis(time), initial.takeIf { sequence == 1 }, version, os))
        save(data)
        report(AnalyticsState.QUEUED)
        start()
    }

    /** Retry when connectivity returns. A scheduled Retry-After still takes priority. */
    suspend fun flush() {
        lock.withLock { start() }?.join()
    }

    private fun start(): Job? {
        if (!scope.isActive || !enabled || !visible || state?.events.isNullOrEmpty()) return null
        writer?.let { return it }
        timer?.cancel()
        val job = scope.launch(start = CoroutineStart.LAZY) { drain() }
        writer = job
        job.start()
        return job
    }

    private suspend fun drain() {
        val current = currentCoroutineContext().job
        while (current.isActive) {
            var outgoing: AppEventsRequest? = null
            guarded {
                if (current !== writer) return@guarded
                val data = checkNotNull(state)
                if (prune(data)) save(data)
                val wait = maxOf(data.retryAt, data.until) - now()
                if (!visible || data.events.isEmpty() || wait > 0) {
                    writer = null
                    if (visible && data.events.isNotEmpty()) {
                        report(if (data.until > now()) AnalyticsState.LIMITED else AnalyticsState.RETRYING)
                        timer = scope.launch {
                            delay(wait)
                            lock.withLock { timer = null; start() }
                        }
                    }
                } else {
                    outgoing = AppEventsRequest(appId, data.id, data.events.take(batchSize))
                }
            }
            val batch = outgoing ?: return
            val failure = try {
                val accepted = send(batch).accepted
                if (accepted.size == batch.events.size && accepted.zip(batch.events).all { (ack, open) ->
                    ack.sequence == open.sequence && (ack.status == "queued" || ack.status == "duplicate")
                }) null else ShortifyException("invalid_response", "Unexpected app receipt")
            } catch (cancelled: CancellationException) {
                // Cancellation of the HTTP exchange alone must not strand the queue behind a completed writer.
                if (!current.isActive) throw cancelled
                ShortifyException("transport_error", "Upload interrupted")
            }
            catch (error: ShortifyException) { error }
            catch (_: Exception) { ShortifyException("transport_error", "Upload failed") }
            guarded {
                if (current === writer) acknowledge(checkNotNull(state), batch.events, failure)
            }
        }
    }

    private suspend fun acknowledge(data: OpenState, sent: List<AppOpen>, error: ShortifyException?) {
        var remove = sent
        if (error != null) {
            val status = error.status
            val indexes = ((error.details as? JsonObject)?.get("indexes") as? JsonArray)
                ?.map { (it as? JsonPrimitive)?.intOrNull ?: -1 }.orEmpty()
            when {
                status == 403 && error.code == "app_analytics_disabled" -> {
                    data.events.clear()
                    data.retryAt = 0
                    save(data)
                    pause()
                    report(AnalyticsState.SERVER_DISABLED)
                    issue(AnalyticsIssue.PAUSED)
                    return
                }
                status == 429 && error.code == "app_analytics_limit" ->
                    data.until = now() + (error.retryAfter ?: 3600L).coerceIn(1, 604800) * 1000
                status == 413 -> if (sent.size > 1) { batchSize = sent.size / 2; return }
                (status == 400 || status == 409) && indexes.isNotEmpty() && indexes.all { it in sent.indices } ->
                    remove = indexes.map { sent[it] }
                status == 0 || status == 429 || status == 408 || status >= 500 || status in 200..299 -> {
                    val delay = (5000L shl minOf(8, failures++))
                    data.retryAt = now() + maxOf((error.retryAfter ?: 0L).coerceIn(0, 604800) * 1000,
                        minOf(900000L, delay + Random.nextLong(delay / 2)))
                    save(data)
                    return
                }
                else -> {
                    pause()
                    report(if (status == 401 || status == 403) AnalyticsState.INVALID_CREDENTIALS else AnalyticsState.PAUSED)
                    issue(AnalyticsIssue.PAUSED)
                    return
                }
            }
            issue(AnalyticsIssue.DROPPED)
        }
        val sequences = remove.map { it.sequence }.toSet()
        data.events.removeAll { it.sequence in sequences }
        data.retryAt = 0
        failures = 0
        batchSize = 50
        save(data)
        when {
            data.until > now() -> report(AnalyticsState.LIMITED)
            error == null -> report(if (data.events.isEmpty()) AnalyticsState.ACCEPTED else AnalyticsState.QUEUED,
                sent.last().sequence)
            data.events.isEmpty() -> report(AnalyticsState.PAUSED)
        }
    }
}
