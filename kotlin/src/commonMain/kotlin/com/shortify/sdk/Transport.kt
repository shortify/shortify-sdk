package com.shortify.sdk

import io.ktor.client.HttpClient
import io.ktor.client.HttpClientConfig
import io.ktor.client.plugins.HttpRequestTimeoutException
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.timeout
import io.ktor.client.request.accept
import io.ktor.client.request.header
import io.ktor.client.request.request
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpMethod
import io.ktor.http.Url
import io.ktor.http.contentType
import io.ktor.http.isSuccess
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

/** Reuse one client and close it when its owner is finished. No global keys or device storage. */
class ShortifyConfig(
    val baseUrl: String = "https://api.shortify.com",
    val environment: String = "live",
    val timeoutMillis: Long = 10_000,
) {
    init {
        val origin = Url(baseUrl)
        val local = origin.host in setOf("localhost", "127.0.0.1", "[::1]")
        require(origin.protocol.name == "https" || (local && origin.protocol.name == "http")) {
            "Use HTTPS except on loopback"
        }
        require(baseUrl.matches(Regex("https?://[a-zA-Z0-9.\\-\\[\\]:]+/?")) && origin.host.isNotBlank()) {
            "Use an origin without a path, credentials, query or fragment"
        }
        require(environment.isNotBlank() && environment.all { it.code in 33..126 }) { "Invalid environment" }
        require(timeoutMillis > 0) { "Timeout must be positive" }
    }
}

@Serializable
data class Pagination(val limit: Int, val nextCursor: String?, val hasMore: Boolean)

data class Response<T>(val data: T, val requestId: String, val pagination: Pagination? = null)

class ShortifyException(
    val code: String,
    message: String,
    val status: Int = 0,
    val requestId: String? = null,
    val retryAfter: Long? = null,
    val details: JsonElement? = null,
) : Exception(message)

internal expect val nativePlatform: String?
internal expect fun defaultClient(): HttpClient

internal fun HttpClientConfig<*>.configureTransport() {
    expectSuccess = false
    followRedirects = false
    install(HttpTimeout)
}

internal enum class Scope(val path: String, vararg val prefixes: String) {
    SERVER("", "sk_live_", "sk_web_"),
    SHORT("client/short-links/", "pk_live_", "sk_mobile_"),
    APP("client/deep-links/", "pk_app_live_", "sk_app_", "sk_deep_"),
}

internal val wireJson = Json { ignoreUnknownKeys = true }

internal class Transport(
    private val scope: Scope,
    private val key: String,
    private val config: ShortifyConfig,
    private val platform: String? = nativePlatform,
    createClient: () -> HttpClient = ::defaultClient,
) : AutoCloseable {
    init {
        require(scope.prefixes.any { key.length > it.length && key.startsWith(it) } && key.all { it.code in 33..126 }) {
            "Wrong Shortify key for ${scope.name.lowercase()} scope"
        }
        require(if (scope == Scope.SERVER) platform == null else platform == "android" || platform == "ios") {
            "Use the server SDK on JVM and scoped clients on Android and iOS"
        }
    }

    private val client = createClient()

    override fun close() = client.close()

    internal fun compatible(other: Transport) =
        key == other.key && config.timeoutMillis == other.config.timeoutMillis

    internal fun analyticsKey(appId: String): Pair<String, Boolean> {
        require(scope == Scope.APP && appId.matches(Regex("[A-Za-z0-9_-]{1,128}")))
        require(config.environment == "live" || config.environment == "test")
        val origin = Url(config.baseUrl)
        val name = listOf("opens-v1", origin.protocol.name, origin.host.lowercase(), origin.port,
            appId, platform, config.environment).joinToString("|")
        return name to (config.environment == "test")
    }

    suspend inline fun <reified T> call(
        path: String,
        body: JsonObject? = null,
        method: HttpMethod = if (body == null) HttpMethod.Get else HttpMethod.Post,
        query: Map<String, String> = emptyMap(),
        idempotencyKey: String? = null,
        expectedStatus: Int? = null,
    ): Response<T> {
        if (idempotencyKey != null) require(idempotencyKey.length in 1..255 && idempotencyKey.all { it.code in 33..126 })
        val response = try {
            client.request(config.baseUrl.trimEnd('/') + "/v1/" + scope.path + path) {
                this.method = method
                timeout { requestTimeoutMillis = config.timeoutMillis }
                url { query.forEach { (name, value) -> parameters.append(name, value) } }
                accept(ContentType.Application.Json)
                header("api-key", key)
                header("x-shortify-sdk-name", "shortify-kotlin")
                header("x-shortify-sdk-version", "0.2.1")
                if (platform != null) {
                    header("x-shortify-platform", platform)
                    header("x-shortify-environment", config.environment)
                }
                if (idempotencyKey != null) header("Idempotency-Key", idempotencyKey)
                if (body != null) {
                    contentType(ContentType.Application.Json)
                    setBody(body.toString())
                }
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: HttpRequestTimeoutException) {
            throw ShortifyException("timeout", "Shortify request timed out")
        } catch (_: Exception) {
            throw ShortifyException("transport_error", "Shortify request failed")
        }

        val status = response.status.value
        val retry = response.headers[HttpHeaders.RetryAfter]?.toLongOrNull()
        var id = response.headers["X-Request-Id"]
        try {
            val result = wireJson.parseToJsonElement(response.bodyAsText()).jsonObject
            id = result["requestId"]?.jsonPrimitive?.contentOrNull ?: id
            if (!response.status.isSuccess() || !result.getValue("success").jsonPrimitive.boolean) {
                val error = result.getValue("error").jsonObject
                throw ShortifyException(error.getValue("code").jsonPrimitive.content,
                    error.getValue("message").jsonPrimitive.content, status, id, retry, error["details"])
            }
            require(expectedStatus == null || status == expectedStatus)
            val data = result.getValue("data")
            val pagination = result["pagination"]?.let { wireJson.decodeFromJsonElement<Pagination>(it) }
            require(data is JsonObject || data is JsonArray && pagination != null)
            require(pagination?.hasMore != true || !pagination.nextCursor.isNullOrEmpty())
            return Response(wireJson.decodeFromJsonElement<T>(data), requireNotNull(id), pagination)
        } catch (error: CancellationException) {
            throw error
        } catch (error: ShortifyException) {
            throw error
        } catch (_: Exception) {
            throw ShortifyException("invalid_response", "Invalid Shortify response", status, id, retry)
        }
    }

    suspend fun publish(events: List<CustomerEvent>): Response<EventReceipt> {
        require(events.size in 1..50) { "Send 1 to 50 events at a time" }
        return call("events", buildJsonObject { put("events", wireJson.encodeToJsonElement(events)) })
    }
}
