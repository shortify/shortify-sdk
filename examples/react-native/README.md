# Shortify for React Native

A bare React Native 0.89 app using `@shortify/sdk/native` from npm. See [Link lab setup and attribution tests](../mobile.md).

| Setting | Sample value or file |
| --- | --- |
| Android application ID | `com.shortifynative` |
| iOS bundle ID | `com.shortify.samples.native` |
| Host, App API Key and test switches | [config.json](config.json) |
| App Links | [AndroidManifest.xml](android/app/src/main/AndroidManifest.xml) |
| Universal Links | [ShortifyNative.entitlements](ios/ShortifyNative/ShortifyNative.entitlements) |

Use Node 22.11+ and npm. For Android install JDK 21, SDK 37, NDK 28.2.13676358 and CMake 3.22.1. For iOS use Xcode and CocoaPods. Run the following from this directory after editing the configuration.

```sh
npm ci
npm test -- --runInBand
npm run android
```

For iOS run `(cd ios && pod install)` and `npm run ios`. You can also open `ios/ShortifyNative.xcworkspace` and run the ShortifyNative scheme. Keep Metro running for debug builds. Use `npm start` if it does not start automatically.

[App.tsx](App.tsx) queues launch and foreground URLs from Linking. The iOS scene delegate forwards both kinds to React Native. [links.ts](links.ts) installs a URL parser, creates the app-scoped client, checks metadata and saves the first-open marker in AsyncStorage. The Android request identifies this sample by its application name and runtime.

For a routing check without host association, run `xcrun simctl openurl booted shortifyrn://open/tea` or `adb shell am start -a android.intent.action.VIEW -d shortifyrn://open/tea`. The app still needs a configured host and App API Key to resolve the product.

## Google Play Install Referrer

Follow the [internal testing setup](../mobile.md#google-play-deferred-installs) before building. After consent, enable `testAnalytics` in [config.json](config.json) and leave both click fields empty. [PlayPackage.kt](android/app/src/main/java/com/shortifynative/PlayPackage.kt) exposes the validated ID through `NativeModules.ShortifyPlay.attributionId()`. [restore](links.ts) redeems it with `client.firstOpen({ attributionId })` on an eligible Android launch without a URL. A missing referrer skips attribution.
