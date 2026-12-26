# Shortify for Java

A synchronous Java 17+ backend client with Java HTTP and Gson. For an Android Java app use [ShortifyAndroid](../docs/android.md#java-activity). A server credential must never ship in a mobile application.

## Install

In Gradle, [configure the Shortify repository](../docs/maven.md#gradle) in settings, then add this dependency to your backend.

```kotlin
dependencies { implementation("com.shortify:shortify-java:0.1.0") }
```

With Maven, add this repository to `<repositories>` in `pom.xml`.

```xml
<repository>
  <id>shortify</id>
  <url>https://maven.shortify.com</url>
  <releases><checksumPolicy>fail</checksumPolicy></releases>
  <snapshots><enabled>false</enabled></snapshots>
</repository>
```

Then add this entry to `<dependencies>`. See [the complete Maven example](../docs/maven.md#apache-maven).

```xml
<dependency>
  <groupId>com.shortify</groupId>
  <artifactId>shortify-java</artifactId>
  <version>0.1.0</version>
</dependency>
```

See [local builds](../docs/testing.md) for testing a checkout.

## Create and measure

```java
import com.shortify.sdk.Shortify;
import com.shortify.sdk.ShortifyException;
import java.util.Map;

public final class Shop {
    private final Shortify api = new Shortify(System.getenv("SHORTIFY_SERVER_KEY"));

    public String createTeaLink(String operationId) {
        var result = api.links.create(Map.of(
            "url", "https://example.com/products/tea",
            "domain", "go.example.com",
            "title", "Tea"
        ), operationId);
        return result.data().shortLink();
    }

    public long clicks(String linkId) {
        return api.analytics.link(linkId, Map.of("range", "7d")).data().summary().totalClicks();
    }
}
```

Reuse a client across threads. For simple creates use `api.links.create(url, domain)` or `api.deepLinks.create(appId, key)`. The map overload accepts exact JSON field names, nested objects and an optional idempotency key. A given key should identify one logical job. Use a mutable map or `Collections.singletonMap("comments", null)` for a PATCH that clears a field. `Map.of` rejects null values.

## Other operations

- Both link groups have `get`, `list`, `update` and permanent `delete`. `api.domains.list()` and `api.domains.get(id)` inspect domains.
- `api.analytics.app(appId)` reads an app report. `api.analytics.events(Map.of("eventType", "customer_event"))` exports raw events. Continue any list with `page.pagination().nextCursor()` while `hasMore()` is true. Keep the original filters.
- `api.events.track("view_item", linkId)` sends a single event. For a stable event ID and properties use `api.events.publish(List.of(Map.of("name", "purchase", "linkId", linkId, "eventId", eventId)))`. Batches contain 1–50 events.

Use `new Shortify(key, URI.create(origin), Duration.ofSeconds(10))` for custom configuration. Keep blocking calls off UI and event-loop threads. Catch `ShortifyException` and inspect `code()`, `status()`, `requestId()`, `retryAfter()` and `details()`. See the [API reference](../docs/api.md) in the source checkout.
