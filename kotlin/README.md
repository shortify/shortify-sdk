# Shortify for Kotlin Multiplatform

One Gradle dependency selects the Android, iOS or JVM variant. Use suspending functions from Android and iOS shared code. `ShortifyServer` exists only in the JVM variant. Android Java callers use `ShortifyAndroid`. Native Swift callers can use the separate [Swift Package](../swift/README.md).

## Install

Add the [Shortify repository](../docs/maven.md#gradle) in `settings.gradle.kts` alongside `mavenCentral()` and `google()`.

```kotlin
// Inside dependencyResolutionManagement.repositories
exclusiveContent {
    forRepository { maven { url = uri("https://maven.shortify.com") } }
    filter { includeGroup("com.shortify") }
}
```

In a Kotlin Multiplatform module, add

```kotlin
kotlin {
    sourceSets.commonMain.dependencies {
        implementation("com.shortify:shortify:0.2.0")
    }
}
```

Use the [local build instructions](../docs/testing.md) to try a checkout.

For a single Android or JVM module use `dependencies { implementation("com.shortify:shortify:0.2.0") }`. Android requires API 24+, Java 17 bytecode and a compatible Kotlin compiler. This build uses Kotlin 2.5.0 and AGP 9.5.3. If AGP's built-in compiler reports incompatible Kotlin metadata, align its classpath using `kotlin("android") version "2.5.0" apply false` as shown in the [sample build](../examples/android/build.gradle.kts). iOS targets are `iosArm64` and `iosSimulatorArm64`. Ktor uses OkHttp on Android/JVM and Darwin on iOS.

## Shared mobile code

```kotlin
import com.shortify.sdk.*
import kotlinx.serialization.json.*

class ProductLinks(appKey: String) : AutoCloseable {
    private val app = DeepLinks(appKey)

    suspend fun product(url: String): String? {
        val link = app.handleLink(url, "go.example.com") ?: return null
        val fields = link.objects ?: return null
        if (fields["screen"] != JsonPrimitive("product")) return null
        return (fields["sku"] as? JsonPrimitive)?.takeIf { it.isString }?.content
    }

    suspend fun firstOpen(id: String): ResolvedLink? =
        app.firstOpen(Attribution(attributionId = id)).data.deferredDeepLink

    override fun close() = app.close()
}
```

Validate the returned product ID before navigating. Call `product` from your [Android activity](../docs/android.md) or [iOS entry point](../docs/ios.md). The iOS host application supplies the bridge to its shared Kotlin code. The SDK does not install platform listeners.

Both `ShortLinks(clientKey)` and `DeepLinks(appKey)` support `resolve(url)`, `resolve(LinkRef.id(id))`, `click`, `track`, `publish` and `handleLink`. Use `LinkRef.path(domain, key)` for a pair. `DeepLinks` also exposes `resolveKey`, `clickKey`, `deferred` and `firstOpen`. Use one shared client per configuration and close it with its owner. For Android Java usage and Google Play attribution see [the Android guide](../docs/android.md).

```kotlin
val click = app.click(LinkRef.id(linkId)).data
app.track("item_selected", clickId = click.clickId, eventId = actionId,
    properties = buildJsonObject { put("sku", "tea") })
```

Only send a click for a real interaction. Record the event once with a stable `actionId`. For a separate install conversion pass `eventType = OpenType.INSTALL`. An eligible first open consumes the deferred route.

## Kotlin server

Use this in a JVM backend, outside mobile code. Kotlin's `use` closes the client for a short job. Long-running services should reuse the client until shutdown.

```kotlin
import com.shortify.sdk.*
import kotlinx.serialization.json.*

suspend fun createOffer(jobId: String): String {
    val serverKey = requireNotNull(System.getenv("SHORTIFY_SERVER_KEY"))
    return ShortifyServer(serverKey).use { api ->
        val result = api.deepLinks.create(
            appId = requireNotNull(System.getenv("SHORTIFY_APP_ID")),
            key = "tea",
            objects = buildJsonObject { put("screen", "product"); put("sku", "tea") },
            idempotencyKey = jobId,
        )
        result.data.shortLink
    }
}
```

- `api.links.create(url, domain)` creates an ordinary link. Use the optional `fields` JSON object for advanced input. Both link groups offer `get`, `list`, `update` and permanent `delete`. Use `buildJsonObject { put("comments", JsonNull) }` to clear a note.
- `api.domains.list()` and `api.domains.get(id)` return workspace domains. Continue list calls with `cursor = page.pagination?.nextCursor` only while `page.pagination?.hasMore == true`.
- `api.analytics.link(id)`, `api.analytics.app(appId)` and `api.analytics.events(eventType = "customer_event")` read analytics.
- `api.track(CustomerEvent("purchase", linkId = id, eventId = orderId))` and `api.publish(events)` send product events.

Pass `ShortifyConfig(baseUrl = origin, environment = "live", timeoutMillis = 10_000)` as the second constructor argument when needed. Catch `ShortifyException` for `code`, `status`, `requestId`, `retryAfter` and `details`. Let coroutine cancellation propagate. See [HTTP behavior](../docs/api.md) and [one-time redemption](../docs/attribution.md).

## App opens

Use `Shortify.initialize` in Android `Application.onCreate` or your iOS bootstrap. Java callers use `ShortifyAndroid.initialize`. Android process lifecycle support is included.

With [automatic app opens](https://github.com/shortify/shortify-sdk/blob/main/docs/mobile-analytics.md), provide the App ID, App API Key, `autoTrackOpens` and saved consent. Only a grant starts collection. Save later changes and apply them through `setConsent`. Denial stops uploads and clears local analytics. Leave launch history unknown unless you have reliable evidence. Linked first opens and custom events remain explicit.
