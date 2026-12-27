# Android App Links

The [Kotlin Multiplatform package](../kotlin/README.md) includes a native Android library and an asynchronous Java facade. The [sample project](../examples/android/README.md) demonstrates both. Its minimum is Android API 24. Use the **App API Key** for a deep-link app. For ordinary short links use `ShortLinks` and the **Short-link Client Key**.

## Associate your domain

1. Configure your Android application ID, HTTPS host, signing certificate SHA-256 fingerprints and Play Store URL in the Shortify deep-link app. Include the certificate that signs the installed app. If you use Play App Signing, verify the app signing certificate used for distribution.
2. Fetch `https://go.example.com/.well-known/assetlinks.json` on the actual host. Check the package name, certificate and `delegate_permission/common.handle_all_urls` relation. Verify each hostname you support.
3. Add a filter to the activity that owns navigation. Replace the example host with your exact host. Keep the launcher filter separate. Use a separate filter for an unrelated URL pattern.

```xml
<activity android:name=".MainActivity" android:exported="true"
    android:launchMode="singleTop">
    <intent-filter android:autoVerify="true">
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="http" />
        <data android:scheme="https" />
        <data android:host="go.example.com" />
    </intent-filter>
</activity>
```

Android's web association filter declares both schemes. The SDK accepts only HTTPS when routing. Decline or safely handle HTTP in your app. The SDK manifest contributes `android.permission.INTERNET`. The library does not enable arbitrary cleartext traffic.

## Kotlin activity

Add the [Shortify repository and Android dependency](maven.md#gradle). The snippet assumes an AndroidX activity with `lifecycleScope` and an activity-owned client. Create the UI before calling `receive`. An app-scoped client should be closed by its longer-lived owner.

```kotlin
private val links by lazy { DeepLinks(getString(R.string.app_key)) }
private var lookup: Job? = null

override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    // Create the UI and restore any existing navigation first.
    if (state == null) receive(intent)
}

override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    receive(intent)
}

private fun receive(intent: Intent) {
    lookup?.cancel()
    lookup = lifecycleScope.launch {
        try {
            val link = links.handleIntent(intent, "go.example.com") ?: return@launch
            val fields = link.objects ?: return@launch
            if (fields["screen"] == JsonPrimitive("product") && fields["sku"] == JsonPrimitive("tea")) {
                showTea() // Replace with an allowlisted app route.
            }
        } catch (error: ShortifyException) {
            showHome()
        }
    }
}

override fun onDestroy() {
    lookup?.cancel()
    links.close()
    super.onDestroy()
}
```

Import `com.shortify.sdk.*`, `kotlinx.coroutines.Job`, `kotlinx.coroutines.launch`, `androidx.lifecycle.lifecycleScope` and `kotlinx.serialization.json.JsonPrimitive`. The helper checks the action, scheme, host, port and credentials. It ignores extras and never launches a URL. Treat every exported intent as untrusted, even with domain verification.

## Java activity

Use the **Android** artifact, which exposes `ShortifyAndroid`. The separate Java server SDK uses Java's desktop HTTP client and belongs on a backend. Keep futures tied to your activity or other owner. Handle UI changes on the main thread.

```java
AsyncDeepLinks links = ShortifyAndroid.deepLinks(getString(R.string.app_key));
links.handleIntent(getIntent(), "go.example.com").whenComplete((link, error) ->
    runOnUiThread(() -> {
        if (isFinishing() || isDestroyed()) return;
        if (error != null) showHome();
        else if (link != null) routeKnownProduct(link.getObjects());
    })
);
```

Call the same handler for `onNewIntent`. Cancel a superseded future and call `links.close()` when the owner is destroyed. Never block the UI thread with `get()` or `join()`. See the [runnable Java consumer test](../examples/android/src/androidTest/java/com/shortify/example/JavaClientTest.java).

For a consented action that your app handles directly, chain futures to associate a product event with the new click. Keep the same `actionId` when retrying the event. Retries should use the original click ID.

```java
links.clickId(link.getLinkId())
    .thenCompose(click -> links.trackClick(
        "item_selected", click.getData().getClickId(), actionId
    ))
    .whenComplete((receipt, error) -> {
        if (error != null) handleFailure(error);
    });
```

## Google Play installs

After consent, check once on the first eligible launch. The Android artifact includes Google's Install Referrer implementation. `playAttribution` closes the connection and returns an attribution ID only when the referrer contains a valid Shortify UUID. A null result represents an organic, unsupported, unavailable or timed-out lookup. The app controls whether to retry a temporary failure.

If another component already reads the Play referrer, use `playAttributionFromReferrer(raw)` with its result to avoid a second service connection. The helper extracts a single UUID and discards unrelated fields. Keep the raw referrer out of logs.

Java callers can use `links.firstOpenFromPlay(context)` to read and redeem, or `links.firstOpenFromReferrer(raw)` when they already have the string. Both return a future with a nullable response. Handle an empty result by opening the app normally.

```kotlin
suspend fun claimInstall(context: Context, links: DeepLinks): ResolvedLink? {
    val token = playAttribution(context) ?: return null
    val open = links.firstOpen(token).data
    return open.deferredDeepLink.takeIf { open.matched }
}
```

Handle `ShortifyException` in the caller and continue normal startup on failure. The Java equivalent is `links.firstOpenFromPlay(context)`, returning a future whose response can be null. Do not call `deferred` after consuming a first open. A sideloaded emulator build can exercise URL handling but does not prove Play delivery.

## Verify a release candidate

On Android 12 or later, use a test device with a signed build. Allow time for the asynchronous domain check before reading the result. An explicit component launch bypasses the domain chooser and cannot establish successful verification.

```sh
adb shell pm verify-app-links --re-verify com.example.shop
adb shell pm get-app-links com.example.shop
adb shell am start -W -a android.intent.action.VIEW \
  -c android.intent.category.BROWSABLE -d https://go.example.com/tea
```

Confirm the host is verified, then test a cold start, a warm start, an invalid host and an expired link. Test an actual Play install through the configured store fallback and confirm a single matched route. Test a second launch and an organic install as well.

See Android's [App Links setup](https://developer.android.com/training/app-links/add-applinks), [verification commands](https://developer.android.com/training/app-links/verify-applinks), [deep-link safety guidance](https://developer.android.com/privacy-and-security/risks/unsafe-use-of-deeplinks) and [Play Install Referrer library](https://developer.android.com/google/play/installreferrer/library).

## App traffic

For [automatic app opens](mobile-analytics.md#android-and-java), call `Shortify.initialize` in `Application.onCreate` or `ShortifyAndroid.initialize` from Java. Set `autoTrackOpens` and pass saved consent. No manual lifecycle calls are required. Apply later decisions with `setConsent`. App opens are independent of first-open attribution. Pass existing or unknown on upgrade unless you can establish a genuine first launch.
