# Shortify for Flutter

A Flutter app using `shortify` from pub.dev. See [Link lab setup and attribution tests](../mobile.md).

| Setting | Sample value or file |
| --- | --- |
| Android application ID | `com.shortify.samples.link_lab` |
| iOS bundle ID | `com.shortify.samples.linkLab` |
| Host, App API Key and test switches | [lib/config.dart](lib/config.dart) |
| App Links | [AndroidManifest.xml](android/app/src/main/AndroidManifest.xml) |
| Universal Links | [Runner.entitlements](ios/Runner/Runner.entitlements) |

Use Flutter 3.50.4 with Dart 3.14.4 or a compatible newer release. For Android install JDK 21, SDK platforms 35 and 36, and NDK 28.2.13676358. For iOS use Xcode and the Runner workspace. Run these commands from this directory after editing the configuration.

```sh
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d DEVICE_ID
```

[main.dart](lib/main.dart) subscribes once to the launch and foreground stream from `app_links`. Built-in Flutter deep linking is disabled so the same URL is handled once. [links.dart](lib/links.dart) uses the native Dart client, validates product metadata and saves the attempt marker with SharedPreferencesAsync.

For a routing check without host association, run `xcrun simctl openurl booted shortifyflutter://open/tea` or `adb shell am start -a android.intent.action.VIEW -d shortifyflutter://open/tea`. A configured host and App API Key are still required.
