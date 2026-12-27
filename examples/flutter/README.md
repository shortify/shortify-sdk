# Shortify for Flutter

A Flutter app using the [Flutter plugin](../../flutter/README.md) and Dart core from this checkout. See [Link lab setup and attribution tests](../mobile.md).

| Setting | Sample value or file |
| --- | --- |
| Android application ID | `com.shortify.samples.link_lab` |
| iOS bundle ID | `com.shortify.samples.linkLab` |
| Host, App API Key and test switches | [lib/config.dart](lib/config.dart) |
| App Links | [AndroidManifest.xml](android/app/src/main/AndroidManifest.xml) |
| Universal Links | [Runner.entitlements](ios/Runner/Runner.entitlements) |

Use Flutter 3.50.4 with Dart 3.14.4 or a compatible newer release. For Android install JDK 21, SDK platforms 35, 36 and 37.0, and NDK 28.2.13676358. For iOS use Xcode and the Runner workspace. Run these commands from this directory after editing the configuration.

```sh
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d DEVICE_ID
```

The sample resolves both packages through [pubspec.yaml](pubspec.yaml). For a local Android artifact run `sh check.sh kotlin` at the repo root, then `ORG_GRADLE_PROJECT_shortifyLocal=true flutter run -d DEVICE_ID` here.

[main.dart](lib/main.dart) subscribes once to the launch and foreground stream from `app_links`. Built-in Flutter deep linking is disabled so the same URL is handled once. [links.dart](lib/links.dart) uses the native Dart client, validates product metadata and saves the attempt marker with SharedPreferencesAsync.

For a routing check without host association, run `xcrun simctl openurl booted shortifyflutter://open/tea` or `adb shell am start -a android.intent.action.VIEW -d shortifyflutter://open/tea`. A configured host and App API Key are still required.

## Google Play Install Referrer

Follow the [internal testing setup](../mobile.md#google-play-deferred-installs) before building. After consent, enable `testAnalytics` in [lib/config.dart](lib/config.dart) and leave both click fields empty. [MainActivity.kt](android/app/src/main/kotlin/com/shortify/samples/link_lab/MainActivity.kt) returns the validated ID over the `shortify/play` method channel. [restore](lib/links.dart) passes `Attribution.id(id)` to `firstOpen` on an eligible Android launch without a URL. A missing referrer skips attribution.

## Test foreground opens

Set `analyticsAppId` and the App API Key in [lib/config.dart](lib/config.dart) for an enabled [test app](../../docs/mobile-analytics.md). Leave the ID empty to hide the controls. This opt-in is separate from `testAnalytics`, which controls link attribution. Allow test opens, background the whole app, return and stop collection. Verify two Test opens and one first seen with unknown history. Clear saved opens to remove any local queue without granting permission.

Automatic tracking starts in [main](lib/main.dart) with the saved consent choice. No manual foreground or install event is needed. The delivery state and last accepted sequence show server progress. Restart while permission is granted to confirm the sequence advances. After withdrawal, restart again and confirm there is no upload. Previous receipts remain on the server.
