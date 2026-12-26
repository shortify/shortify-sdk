package com.shortify.sdk;

import org.junit.Test;
import org.junit.Assume;
import java.net.URI;
import java.time.Duration;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import static org.junit.Assert.*;

public final class ShortifyTest {
    @Test
    public void invalidInputsAreLocal() {
        assertThrows(IllegalArgumentException.class, () -> new Shortify("pk_live_test"));
        assertThrows(IllegalArgumentException.class,
            () -> new Shortify("sk_live_test", URI.create("http://example.org"), Duration.ofSeconds(1)));
        var api = new Shortify("sk_web_legacy");
        assertThrows(IllegalArgumentException.class, () -> api.links.get(".."));
        assertThrows(IllegalArgumentException.class, () -> api.events.publish(List.of()));
        assertThrows(IllegalArgumentException.class, () -> api.events.publish(Collections.nCopies(51, Map.of())));
    }

    @Test
    public void httpContract() {
        String origin = System.getenv("SHORTIFY_MOCK_URL");
        Assume.assumeNotNull(origin);
        var api = new Shortify("sk_live_test", URI.create(origin), Duration.ofSeconds(5));
        String search = "A + B/東京";
        var page = api.links.list(Map.of("limit", 2, "search", search, "archived", false));
        assertEquals("req_1", page.requestId());
        assertEquals("link_1", page.data().get(0).id());
        assertNull(page.data().get(1).objects());
        assertTrue(api.links.list(Map.of("limit", 2, "search", search, "archived", false,
            "cursor", page.pagination().nextCursor())).data().isEmpty());
        api.links.create(Map.of("domain", "go.example.com", "url", "https://example.com/item"), "create-1");
        api.deepLinks.create(Map.of("appId", "app_1", "key", "offer", "objects", Map.of("sku", "A1")), "create-2");
        assertEquals("deep_1", api.deepLinks.list().data().get(0).id());
        for (Shortify.LinkCollection group : List.of(api.links, api.deepLinks)) {
            String id = group == api.links ? "link_1" : "deep_1";
            assertEquals("A1", group.get(id).data().objects().get("sku").getAsString());
            assertNull(group.update(id, Collections.singletonMap("comments", null)).data().comments());
            assertTrue(group.delete(id).data().deleted());
        }
        assertEquals(1, api.domains.list().data().size());
        assertTrue(api.domains.get("dom_1").data().verified());
        assertEquals(9, api.analytics.link("link_1", Map.of("traffic", "bots", "range", "30d")).data().summary().totalClicks());
        assertEquals(0, api.analytics.app("app_1").data().topLinks().size());
        assertEquals("purchase", api.analytics.events(Map.of("eventType", "customer_event")).data().get(0).sdkEventName());
        var event = Map.of("name", "purchase", "eventId", "sale-1", "linkId", "link_1",
            "properties", Map.of("amount", 12.5, "trial", false));
        assertEquals("duplicate", api.events.publish(List.of(event, event)).data().accepted().get(1).status());

        var error = assertThrows(ShortifyException.class, () -> api.links.get("limited"));
        assertEquals("rate_limited", error.code());
        assertEquals(429, error.status());
        assertEquals(Long.valueOf(7), error.retryAfter());
        assertEquals("req_1", error.requestId());
        assertEquals(307, assertThrows(ShortifyException.class, () -> api.links.get("redirect")).status());
        assertEquals("invalid_response", assertThrows(ShortifyException.class, () -> api.links.get("broken")).code());
    }
}
