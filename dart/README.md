# Shortify for Dart and Flutter

A dependency-free `dart:io` client for Android and iOS. Requires Dart 3.4 or later. Flutter web applications should use the [browser SDK](https://github.com/shortify/shortify-sdk/blob/main/javascript/README.md#browser) through a web integration.

## Install

```sh
flutter pub add shortify
```

For Android include `<uses-permission android:name="android.permission.INTERNET" />` in the app's main manifest. Follow [App Links](https://github.com/shortify/shortify-sdk/blob/main/docs/android.md) or [Universal Links](https://github.com/shortify/shortify-sdk/blob/main/docs/ios.md) to configure the OS. Pass the initial URL and subsequent URI callbacks from your existing router or deep-link plugin to one handler. The package registers no automatic listener.

```dart
import 'package:shortify/shortify.dart';

final app = DeepLinks('pk_app_live_replace_me');

Future<String?> productFor(Uri incoming) async {
  final link = await app.handleLink(incoming, host: 'go.example.com');
  final fields = link?.objects;
  if (fields?['screen'] != 'product') return null;
  final sku = fields?['sku'];
  return sku is String && sku == 'tea' ? sku : null;
}
```

Use `ShortLinks('pk_live_replace_me')` for workspace short links. Both clients support `resolve(LinkRef.id(id))`, `click`, `handleLink`, `track` and `publish`. Resolution returns `response.data` as a `ResolvedLink`. The helper returns the link itself, or null for an untrusted URL. Wait for required consent before collecting an event.

```dart
final click = await app.click(LinkRef.id(linkId));
final receipt = await app.track(
  'item_selected', EventContext.click(click.data.clickId),
  eventId: actionId, properties: {'sku': 'tea', 'units': 1},
);
```

`DeepLinks` adds `resolveKey`, `clickKey`, `firstOpen` and `deferred`. To redeem an explicit ID use `await app.firstOpen(attribution: Attribution.id(id))`. Use `Attribution.playReferrer(raw)` only for an Android referrer from your own native integration. Prefer extracting just the Shortify ID. A successful first open and a deferred lookup consume the same pending route.

`ShortifyConfig` accepts `timeout`, `baseUrl` and `environment`. Platform detection is automatic on device. The `platform` override is useful in Dart VM tests. Catch `ShortifyException` and inspect `code`, `status`, `requestId` and `retryAfter`. An app should still open normally after a failed lookup. See [attribution guidelines](https://github.com/shortify/shortify-sdk/blob/main/docs/attribution.md) for fallbacks and replay behavior.

## App opens

Use the [Flutter adapter](https://github.com/shortify/shortify-sdk/tree/main/flutter) and call `Shortify.initialize` once after `WidgetsFlutterBinding.ensureInitialized()`. Custom Dart hosts can use `MobileSdk.initialize` with their own adapter.

With [automatic app opens](https://github.com/shortify/shortify-sdk/blob/main/docs/mobile-analytics.md), provide the App ID, App API Key, `autoTrackOpens` and saved consent. Only a grant starts collection. Save later changes and apply them through `setConsent`. Denial stops uploads and clears local analytics. Leave launch history unknown unless you have reliable evidence. Linked first opens and custom events remain explicit.
