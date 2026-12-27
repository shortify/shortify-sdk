package com.shortify.sdk;

import com.google.gson.*;
import com.google.gson.reflect.TypeToken;
import java.io.IOException;
import java.lang.reflect.Type;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

/** Reusable, thread-safe Java 17 server client. Never embed the Server API Key in an app. */
public final class Shortify {
    private static final Gson JSON = new GsonBuilder().serializeNulls().setStrictness(Strictness.STRICT).create();
    private final HttpClient client;
    private final String key;
    private final URI origin;
    private final Duration timeout;

    public final Links links = new Links();
    public final DeepLinks deepLinks = new DeepLinks();
    public final Domains domains = new Domains();
    public final Analytics analytics = new Analytics();
    public final Events events = new Events();

    public Shortify(String serverKey) {
        this(serverKey, URI.create("https://api.shortify.com"), Duration.ofSeconds(10));
    }

    public Shortify(String serverKey, URI baseUrl, Duration timeout) {
        if (serverKey == null || !serverKey.matches("sk_(live|web)_[!-~]+")) {
            throw new IllegalArgumentException("Expected a Shortify Server API Key");
        }
        String host = baseUrl.getHost();
        boolean local = host != null && Set.of("localhost", "127.0.0.1", "[::1]").contains(host);
        if (host == null || !("https".equals(baseUrl.getScheme()) || local && "http".equals(baseUrl.getScheme()))
                || baseUrl.getUserInfo() != null || baseUrl.getQuery() != null || baseUrl.getFragment() != null
                || !Set.of("", "/").contains(baseUrl.getPath())) {
            throw new IllegalArgumentException("Use an HTTPS origin or HTTP loopback address");
        }
        this.key = serverKey;
        this.origin = baseUrl;
        this.timeout = timeout;
        this.client = HttpClient.newBuilder().connectTimeout(timeout).followRedirects(HttpClient.Redirect.NEVER).build();
    }

    public record Result<T>(T data, String requestId, Pagination pagination) {}
    public record Pagination(int limit, String nextCursor, boolean hasMore) {}
    public record Link(String id, String title, String url, String domain, String key, String shortLink,
                       String linkType, String deepLinkAppId, Map<String, JsonElement> objects, List<JsonObject> tags,
                       String comments, String desktopOverrideUrl, String androidOverrideUrl, String iosOverrideUrl,
                       String expiresAt, String expiredUrl, boolean passwordProtected, boolean archived, long clicks,
                       long botClicks, String lastClicked, String lastBotClickedAt, String createdAt, String updatedAt,
                       Map<String, JsonElement> tracking, Map<String, JsonElement> socialPreview) {}
    public record DeleteResult(String id, boolean deleted, boolean alreadyDeleted) {}
    public record Domain(String id, String domain, boolean verified, boolean primary, boolean archived,
                         String createdAt, String updatedAt, String routingProvider, String dnsStatus, String tlsStatus,
                         String certificateExpiresAt, String lastCheckedAt, String provisioningError, String placeholder,
                         String expiredUrl, String notFoundUrl) {}
    public record EventReceipt(List<AcceptedEvent> accepted) {}
    public record AcceptedEvent(String eventId, String status) {}
    public record Summary(long humanClicks, long uniqueVisitors, long totalClicks, long botClicks, String lastActivityAt,
                          long launchViewImpressions, long launchViewAutoOpenAttempts,
                          long launchViewPrimaryClicks, long launchViewSecondaryClicks) {}
    public record Report(Summary summary, List<JsonObject> timeseries, List<JsonObject> customerEvents,
                         List<JsonObject> recentEvents, JsonObject launchViewMetrics, List<JsonObject> deviceBreakdown,
                         List<JsonObject> browserBreakdown, List<JsonObject> osBreakdown, List<JsonObject> geoBreakdown,
                         List<JsonObject> geoCountryBreakdown, List<JsonObject> geoRegionBreakdown,
                         List<JsonObject> geoCityBreakdown, List<JsonObject> geoCountryCityBreakdown,
                         List<JsonObject> referrerBreakdown, List<JsonObject> campaignBreakdown,
                         List<JsonObject> destinationBreakdown, List<JsonObject> topLinks) {}
    public record RawEvent(String eventId, String projectId, String linkId, String domain, String linkKey,
                           String linkType, String deepLinkAppId, String occurredAt, String eventType,
                           String responseKind, boolean isBot, String country, String region, String city,
                           String platform, String sdkEventName, String sdkEventId, String sessionId,
                           String clickId, String attributionId, String installId, String externalUserHash,
                           Map<String, String> customerEventProperties) {}

    public abstract class LinkCollection {
        private final String path;
        private LinkCollection(String path) { this.path = path; }

        public Result<Link> create(Map<String, ?> fields) { return create(fields, null); }
        public Result<Link> create(Map<String, ?> fields, String idempotencyKey) {
            return send("POST", path, fields, idempotencyKey, Link.class);
        }
        public Result<Link> get(String linkId) { return read(path + "/" + id(linkId), Map.of(), Link.class); }
        public Result<List<Link>> list() { return list(Map.of()); }
        public Result<List<Link>> list(Map<String, ?> filters) { return page(path, filters, Link.class); }
        public Result<Link> update(String linkId, Map<String, ?> fields) {
            return send("PATCH", path + "/" + id(linkId), fields, null, Link.class);
        }
        /** Permanently delete the link. */
        public Result<DeleteResult> delete(String linkId) {
            return send("DELETE", path + "/" + id(linkId), null, null, DeleteResult.class);
        }
    }

    public final class Links extends LinkCollection {
        private Links() { super("links"); }
        public Result<Link> create(String url, String domain) {
            return create(Map.of("url", url, "domain", domain));
        }
    }

    public final class DeepLinks extends LinkCollection {
        private DeepLinks() { super("deep-links"); }
        public Result<Link> create(String appId, String key) {
            return create(Map.of("appId", appId, "key", key));
        }
    }

    public final class Domains {
        private Domains() {}
        public Result<Domain> get(String domainId) { return read("domains/" + id(domainId), Map.of(), Domain.class); }
        public Result<List<Domain>> list() { return list(Map.of()); }
        public Result<List<Domain>> list(Map<String, ?> filters) { return page("domains", filters, Domain.class); }
    }

    public final class Analytics {
        private Analytics() {}
        public Result<Report> link(String linkId) { return link(linkId, Map.of()); }
        public Result<Report> link(String linkId, Map<String, ?> filters) {
            return read("analytics/links/" + id(linkId), filters, Report.class);
        }
        public Result<Report> app(String appId) { return app(appId, Map.of()); }
        public Result<Report> app(String appId, Map<String, ?> filters) {
            return read("analytics/deep-link-apps/" + id(appId), filters, Report.class);
        }
        public Result<List<RawEvent>> events() { return events(Map.of()); }
        public Result<List<RawEvent>> events(Map<String, ?> filters) {
            return page("analytics/events", filters, RawEvent.class);
        }
    }

    public final class Events {
        private Events() {}
        public Result<EventReceipt> publish(List<? extends Map<String, ?>> events) {
            if (events.isEmpty() || events.size() > 50) throw new IllegalArgumentException("Send 1 to 50 events");
            return send("POST", "events", Map.of("events", events), null, EventReceipt.class);
        }
        public Result<EventReceipt> track(String name, String linkId) {
            return publish(List.of(Map.of("name", name, "linkId", id(linkId))));
        }
    }

    private static String id(String value) {
        if (value == null || !value.matches("[A-Za-z0-9_-]+")) throw new IllegalArgumentException("Invalid resource ID");
        return value;
    }

    private static String encode(Object value) {
        return URLEncoder.encode(value.toString(), StandardCharsets.UTF_8);
    }

    private <T> Result<List<T>> page(String path, Map<String, ?> filters, Class<T> itemType) {
        return read(path, filters, TypeToken.getParameterized(List.class, itemType).getType());
    }

    private <T> Result<T> read(String path, Map<String, ?> filters, Type type) {
        String query = filters.entrySet().stream().filter(e -> e.getValue() != null)
            .map(e -> encode(e.getKey()) + "=" + encode(e.getValue())).collect(Collectors.joining("&"));
        return send("GET", path + (query.isEmpty() ? "" : "?" + query), null, null, type);
    }

    private <T> Result<T> send(String method, String path, Object body, String idempotencyKey, Type type) {
        var builder = HttpRequest.newBuilder(origin.resolve("/v1/" + path)).timeout(timeout)
            .header("api-key", key).header("Accept", "application/json")
            .header("x-shortify-sdk-name", "shortify-java").header("x-shortify-sdk-version", "0.2.0");
        if (idempotencyKey != null) {
            if (!idempotencyKey.matches("[!-~]{1,255}")) throw new IllegalArgumentException("Invalid idempotency key");
            builder.header("Idempotency-Key", idempotencyKey);
        }
        if (body != null) builder.header("Content-Type", "application/json");
        var request = builder.method(method, body == null ? HttpRequest.BodyPublishers.noBody() :
            HttpRequest.BodyPublishers.ofString(JSON.toJson(body))).build();
        HttpResponse<String> response;
        try {
            response = client.send(request, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw new ShortifyException(0, "cancelled", "Shortify request interrupted", null, null, null);
        } catch (IOException error) {
            String code = error instanceof HttpTimeoutException ? "timeout" : "transport_error";
            throw new ShortifyException(0, code, "Shortify request failed", null, null, null);
        }
        int status = response.statusCode();
        String requestId = response.headers().firstValue("X-Request-Id").orElse(null);
        Long retry = response.headers().firstValue("Retry-After").filter(s -> s.matches("[0-9]{1,18}"))
            .map(Long::valueOf).orElse(null);
        try {
            JsonObject envelope = JSON.fromJson(response.body(), JsonObject.class);
            if (envelope.has("requestId")) requestId = envelope.get("requestId").getAsString();
            if (!envelope.getAsJsonPrimitive("success").isBoolean()) throw new JsonParseException("success");
            if (status < 200 || status >= 300 || !envelope.get("success").getAsBoolean()) {
                var error = envelope.getAsJsonObject("error");
                throw new ShortifyException(status, error.get("code").getAsString(), error.get("message").getAsString(),
                    requestId, retry, error.get("details"));
            }
            T data = JSON.fromJson(envelope.get("data"), type);
            Pagination pagination = JSON.fromJson(envelope.get("pagination"), Pagination.class);
            if (data == null || requestId == null || data instanceof List && pagination == null) {
                throw new JsonParseException("Missing result fields");
            }
            return new Result<>(data, requestId, pagination);
        } catch (ShortifyException error) {
            throw error;
        } catch (RuntimeException error) {
            throw new ShortifyException(status, "invalid_response", "Invalid Shortify response", requestId, retry, null);
        }
    }
}
