# Android example

This source build uses the local SDK. The [public Shortify repository](../../docs/maven.md) carries released versions. Open it directly in Android Studio. You need JDK 21, Android SDK 37 (`platforms;android-37.0`, `build-tools;37.0.0`), `ANDROID_HOME` and an API 24+ emulator. From the Shortify repository root run the following.

```sh
sh check.sh kotlin android-build
# Use -PshortifyLocal for subsequent builds
./kotlin/gradlew -p examples/android -PshortifyLocal assembleDebug
```

Open `examples/android` and run the application. With the placeholder key, **Preview product** routes a local object to Green tea. No account or test secret is required. The sample uses the wrapper at `kotlin/gradlew`. You can also install the debug APK in `build/outputs/apk/debug` with `adb -s emulator-5554 install -r build/outputs/apk/debug/shortify-example-debug.apk` from this directory. Substitute your emulator ID.

## Connect to a real app

1. Set `link_host` and `app_key` in [strings.xml](src/main/res/values/strings.xml). Use an **App API Key**. Change the sample application ID in [build.gradle.kts](build.gradle.kts) or register it in a test workspace.
2. Associate the package and signing certificate with the host using the [Android instructions](../../docs/android.md).
3. Create an app link with key `tea` and public metadata `{"screen":"product","sku":"tea"}` in your test workspace.
4. Open the HTTPS link from another app. The **Resolve link** button exercises the same resolution path without testing OS association. See [MainActivity](src/main/java/com/shortify/example/MainActivity.kt) for cold starts and new intents.

## Run offline tests

For a development build against the local SDK, use `sh check.sh kotlin android-build` from the repository root. This sets `-PshortifyLocal` for the sample.

With the original placeholder intact and a dedicated emulator running, execute `ANDROID_SERIAL=emulator-5554 sh check.sh android` from the repository root. The script installs the app and its test package, adds one temporary adb reverse mapping and removes that mapping on exit. The debug configuration allows HTTP to 127.0.0.1 for these tests. Release builds inherit no cleartext exception.

See the [Kotlin integration tests](src/androidTest/java/com/shortify/example/ContractTest.kt) and [Java consumer](src/androidTest/java/com/shortify/example/JavaClientTest.java). The emulator tests do not simulate an actual Play Store delivery.

## Test foreground opens

For [automatic app opens](../../docs/mobile-analytics.md), build the matching SDK and sample together from the repository root. Configure `app_key` and `analytics_app_id` in [strings.xml](src/main/res/values/strings.xml). Leave the ID blank to hide the controls. Allow Test opens, rotate, background the app and return, then stop and clear. Rotation adds no opens. The app reports unknown initial history.

Automatic tracking starts in `SampleApplication.onCreate` with the saved consent choice. No manual foreground or install event is needed. The delivery state and last accepted sequence show server progress. Restart while permission is granted to confirm the sequence advances. After withdrawal, restart again and confirm there is no upload. Previous receipts remain on the server.
