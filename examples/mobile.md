# Shortify Link lab

Run the [React Native](react-native/README.md) or [Flutter](flutter/README.md) tea shop on Android and iOS. Both apps use the published Shortify SDK. A link opens a product and shows the result of each API call. **Green tea** and **Garden mint** preview a resolution without sending clicks or events. External links can also exercise analytics when you opt in.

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
- **Deferred test** — Save a fresh, unclaimed eligible click ID for this app from a test integration. For a simulator-only handoff, set `iosClick` or `androidClick` to this ID locally, rebuild, uninstall the sample, install the new build and launch from the icon without a URL. The app calls `firstOpen` with the pending click and displays the returned product without generating a new click. Remove the value immediately. An already claimed or expired click cannot restore a product.

The direct test models the API sequence. In a shipping app, send a first open only for a real installation after consent. Replace the local test handoff with a trusted source such as Play Install Referrer on Android or a verified account handoff on iOS. A Universal Link alone cannot deliver an identifier through an App Store install. Never embed production click IDs or take them from arbitrary URLs. The lab saves an attempt marker before submission to avoid double counting after an ambiguous timeout. A failed attempt may require a fresh test install and a new click. The sample does not implement store SDKs or a retry queue.

After the test, remove the sample links, app keys, domain configuration and temporary workspace.
