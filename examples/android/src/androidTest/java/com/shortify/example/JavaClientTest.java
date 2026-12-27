package com.shortify.example;

import android.content.Intent;
import android.net.Uri;
import androidx.test.platform.app.InstrumentationRegistry;
import com.shortify.sdk.AsyncDeepLinks;
import com.shortify.sdk.AppEventsRequest;
import com.shortify.sdk.AppOpen;
import com.shortify.sdk.InitialRun;
import com.shortify.sdk.AnalyticsOptions;
import com.shortify.sdk.AndroidAppAnalytics;
import com.shortify.sdk.Consent;
import com.shortify.sdk.ResolvedLink;
import com.shortify.sdk.ShortifyAndroid;
import com.shortify.sdk.ShortifyConfig;
import java.util.concurrent.TimeUnit;
import kotlinx.serialization.json.Json;
import kotlinx.serialization.json.JsonObject;
import org.junit.Test;
import static org.junit.Assert.*;

public class JavaClientTest {
    @Test public void handleAndResolve() throws Exception {
        String base = InstrumentationRegistry.getArguments().getString("shortifyMockUrl");
        ShortifyConfig config = new ShortifyConfig(base, "test", 10000);
        var runner = InstrumentationRegistry.getInstrumentation();
        var application = (android.app.Application) runner.getTargetContext().getApplicationContext();
        var sdk = new java.util.concurrent.atomic.AtomicReference<AndroidAppAnalytics>();
        runner.runOnMainSync(() -> sdk.set(ShortifyAndroid.initialize(application, "java_app", "pk_app_live_test",
            config, new AnalyticsOptions(true, Consent.UNKNOWN, InitialRun.UNKNOWN))));
        assertNull(sdk.get().installationIdForErasure().get(10, TimeUnit.SECONDS));
        runner.runOnMainSync(() -> sdk.get().getAsyncLinks().close());
        try (AsyncDeepLinks app = ShortifyAndroid.deepLinks("pk_app_live_test", config)) {
            Intent view = new Intent(Intent.ACTION_VIEW, Uri.parse("https://go.example.com/offer"));
            ResolvedLink link = app.handleIntent(view, "go.example.com").get(15, TimeUnit.SECONDS);
            assertEquals("deep_1", link.getLinkId());
            JsonObject fields = (JsonObject) Json.Default.parseToJsonElement("{\"amount\":12.5,\"trial\":false}");
            var receipt = app.clickId(link.getLinkId())
                .thenCompose(click -> app.trackClick("purchase", click.getData().getClickId(), "sale-1", fields))
                .get(15, TimeUnit.SECONDS);
            assertEquals("queued", receipt.getData().getAccepted().get(0).getStatus());
            assertNull(app.firstOpenFromReferrer("utm_source=organic").get(15, TimeUnit.SECONDS));
            assertTrue(app.firstOpen("attr_1").get(15, TimeUnit.SECONDS).getData().getMatched());
            var open = new AppOpen(1, "2026-12-01T00:00:00.000Z", InitialRun.EXISTING, "1.0", 15);
            var batch = new AppEventsRequest("app_1", "d184a1c1-44c6-4fa9-b780-27c9820cc28f",
                java.util.Collections.singletonList(open));
            assertEquals("queued", app.recordAppEvents(batch).get(15, TimeUnit.SECONDS)
                .getData().getAccepted().get(0).getStatus());
            assertNull(app.handleIntent(view, "other.example.org").get(15, TimeUnit.SECONDS));
        }
    }
}
