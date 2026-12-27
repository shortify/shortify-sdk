# Shortify Link lab

Run the [React Native](react-native/README.md) or [Flutter](flutter/README.md) tea shop on Android and iOS. Both example apps use the matching SDK sources from this checkout. A link opens a product and shows the result of each API call. **Green tea** and **Garden mint** preview a resolution without sending clicks or events. External links can also exercise analytics when you opt in.

## Connect a test app

1. Register a deep-link app with its own verified HTTPS host in a test workspace. Wait for TLS to be ready. Use separate hosts for the two examples so the OS can choose the correct app.
2. Enter the Android application ID and the SHA-256 fingerprint of the signing certificate. For the debug certificate run `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`. Both examples use local debug signing for development. Never distribute a debug-signed release.
3. For iOS, enter your bundle ID and Apple application identifier prefix (usually the team ID). Enable Universal Links. Choose the same team and identifier in Xcode. Keep the Associated Domains capability enabled. The application identifier **embedded in the simulator build** must match the app ID in the association file.
4. In the sample, replace `links.example.com` in its configuration, Android manifest and iOS entitlements. Set the **App API Key** for that deep-link app in the configuration. Use only a mobile key beginning with `pk_app_live_`. Never put a workspace secret in a mobile app. Keep local test values out of version control.
5. Create both deep links under that app. Set the following public object metadata. The app accepts only these two products, drops query strings and fragments, and checks the resolved domain, key, screen and SKU before displaying a product.

| Key | Objects | Product |
| --- | --- | --- |
| `tea` | `{"screen":"product","sku":"tea"}` | Green tea |
| `mint` | `{"screen":"product","sku":"mint"}` | Garden mint |

## Test the OS handoff

Check the following URLs before installing. Both should return JSON over HTTPS without a redirect. Confirm the package, fingerprint, team and bundle ID.

- `https://YOUR_HOST/.well-known/assetlinks.json`
- `https://YOUR_HOST/.well-known/apple-app-site-association`

On Android, install the app and let verification finish. Set `APP_ID` and `HOST` for your app. The host should show `verified`. Run these commands without a package argument on the VIEW intent so Android chooses the handler.

```sh
adb shell pm get-app-links "$APP_ID"
adb shell am force-stop "$APP_ID"
adb shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "https://$HOST/tea"
adb shell am start -W -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d "https://$HOST/mint"
```

On iOS, install the app and tap each URL from another app such as Messages. You can also use `xcrun simctl openurl booted "https://$HOST/tea"`. If Safari opens, check the identifier and Apple's cached JSON at `https://app-site-association.cdn-apple.com/a/v1/YOUR_HOST`. Test from another app with `UIApplication.open` and `.universalLinksOnly: true` to rule out browser fallback. Reinstall after changing association files. A custom scheme tests app routing alone.

## Test attribution

Analytics are off by default. With consent, set `testAnalytics` to `true` in a disposable test workspace and rebuild. This sends **real** clicks and events. Keep the two click settings empty for the direct link test.

- **Cold start** — Open `/tea` on a fresh install. The sample resolves the link, records a click, and uses the eligible attribution ID to demonstrate one `firstOpen` call. It checks the returned link ID and SKU. Expect **Matched** and **Queued**.
- **Warm start** — Open `/mint` while the app is running. Expect Garden mint and **Already attempted**. Each click has its own `product_view` event. Verify the click IDs in your analytics export after ingestion. Queued means the API accepted the event.
- **Debug-only handoff** — Save a fresh, unclaimed eligible click ID for this app from a test integration. For a simulator-only handoff, set `iosClick` or `androidClick` to this ID locally, rebuild, uninstall the sample, install the new build and launch from the icon without a URL. The app calls `firstOpen` with the pending click and displays the returned product without generating a new click. Remove the value immediately. An already claimed or expired click cannot restore a product.

The direct test models the API sequence. In a shipping app, send a first open only for a real installation after consent. Replace the local test handoff with a trusted source such as Play Install Referrer on Android or a verified account handoff on iOS. A Universal Link alone cannot deliver an identifier through an App Store install. Never embed production click IDs or take them from arbitrary URLs. The lab saves an attempt marker before submission to avoid double counting after an ambiguous timeout. A failed attempt may require a fresh test install and a new click. The lab does not implement a retry queue.

## Automatic app opens

Use a dedicated [enabled app](../docs/mobile-analytics.md) and configure `analyticsAppId` and the App API Key. Keep `testAnalytics` off to isolate opens. The samples initialize once, restore saved consent and let the SDK observe the foreground. They have no reliable launch marker, so install history stays unknown.

1. Start with no permission. Confirm no analytics request.
2. Choose **Allow test opens**. Look for accepted sequence 1, background the app and return. Expect sequence 2.
3. Restart the process. Expect sequence 3 and one active installation in Test. If offline, reconnect and use **Retry delivery**.
4. Choose **Stop and clear** and restart. Expect no new open. Use **Clear any saved opens** to retry a failed clear. Previously accepted events remain on the report.

## Google Play deferred installs

Both Android apps use the published Shortify Android library to read Google Play Install Referrer. The native bridge returns only the validated Shortify attribution ID. Release builds ignore manual click settings. Use a consenting tester in a dedicated workspace and keep analytics disabled outside this test.

1. Set your own unique `applicationId` in `android/app/build.gradle` (React Native) or `android/app/build.gradle.kts` (Flutter) and register it in Play Console. In Shortify’s deep-link app settings, select **I have an Android app**, enter that package name and set **Play Store URL** to `https://play.google.com/store/apps/details?id=YOUR_APPLICATION_ID`. Configure the app-bound key, hostname and test links above. For App Links use the **Play app signing certificate** fingerprint.
2. Install Android SDK platform 37.0 and JDK 21. Enable `testAnalytics`, leave both click fields empty, and use an upload keystore outside the repository. The samples use debug signing for local development. Configure release signing before generating the Android App Bundle with `./gradlew :app:bundleRelease` from the React Native Android directory or `flutter build appbundle` from the Flutter project.
3. Publish to [Google Play internal testing](https://support.google.com/googleplay/android-developer/answer/9845334), enroll your tester and sign in to Play Store and Chrome with that account. Use a Play Store emulator or device with no existing installation. Allow time for the first release to become available.
4. Tap a fresh Shortify HTTPS link in Chrome. If a launch page appears, select **Get the App**. Install from that listing and tap **Open**. Use the enrollment page only to join the test. Sideloaded builds skip Play delivery.
5. Expect **Google Play**, the linked product, **Matched** and **Queued**. Verify the original browser click, matched first open and product view in the workspace. Relaunch from the launcher and verify there is still just one conversion. **No referrer** means the service returned no usable ID (including an organic install, unavailable service or timeout). No first open is submitted in that case.

After the test, remove the sample links, app keys, domain configuration and temporary workspace.
