# Build and test from source

Clone the repository and run the commands from its root. Select only the languages you need. The shared fixture uses Node 24+ and a temporary loopback port. It checks the [OpenAPI contract](../openapi.json), all operations for the selected client, key scope, redirects and error handling. No Shortify credentials are required for tests.

```sh
git clone https://github.com/shortify/shortify-sdk.git
cd shortify-sdk
sh check.sh contract
```

## GitHub Actions

**Check SDKs** runs Swift on `macos-26-intel` and the multiplatform Maven suite on `macos-26`. [Kotlin/Native 2.5 requires Apple silicon](https://kotlinlang.org/docs/native-target-support.html) for Apple builds. The simulator exercises the mobile API independently of the JVM tests. **Release SDKs** uses `xcode-27` for both its `verify` rehearsal and actual releases.

If GitHub reports that it could not assign a hosted Mac, [Retry unassigned SDK checks](../.github/workflows/retry-checks.yml) can retry the affected jobs twice on the current push to `main`. Tests that start and fail, manual cancellations, pull requests and release runs are excluded. The retry workflow has permission to rerun checks and read annotations. It never checks out code or reads build artifacts. You can run the same suites on the other pool by choosing **Check SDKs** or **Release SDKs → verify** on `main`. Neither path publishes packages.

## Choose a package

| Package | Build or install from this checkout | Contract tests |
| --- | --- | --- |
| JavaScript and TypeScript | `cd javascript && npm ci && npm pack`, then install the resulting tarball in the consumer | `sh check.sh javascript` after `npm ci` in `javascript` |
| Python 3.11+ | `python -m pip install ./python` inside a virtual environment | `sh check.sh python` |
| Android, Kotlin Multiplatform and Java | See [Gradle](#gradle) | `sh check.sh java kotlin android-build` |
| Swift 5.9+ | In Xcode add the repository root as a local Swift Package and select `Shortify` | `sh check.sh swift` on macOS |
| Flutter | Use a path dependency to the `dart` folder in pubspec.yaml | `sh check.sh dart` |
| Go 1.22+ | In the consuming module, use `go mod edit -replace github.com/shortify/shortify-sdk/go=/absolute/path/to/shortify-sdk/go` and `go get github.com/shortify/shortify-sdk/go` | `sh check.sh go` with cgo enabled |
| Rust | Use `shortify = { path = "/absolute/path/to/shortify-sdk/rust" }` in Cargo.toml | `sh check.sh rust` with Clippy and rustfmt |
| .NET 8+ | Reference `dotnet/Shortify/Shortify.csproj` | `sh check.sh dotnet` with the .NET 10 SDK |
| PHP 8.2+ | Run `composer install` in the root and load `vendor/autoload.php` | `sh check.sh php` with cURL and JSON |
| Ruby | `ruby -Iruby/lib -rshortify -e 'puts Shortify::Client'` | `sh check.sh ruby` with Minitest |

## Gradle

Use JDK 21 and the included Gradle wrapper. Set `ANDROID_HOME` for the multiplatform build and install Android SDK packages `platforms;android-37.0` and `build-tools;37.0.0`. On Apple silicon with Xcode the multiplatform task also builds iOS device and simulator artifacts. Use the local SDK for the pilot sample with `-PshortifyLocal`, as `sh check.sh kotlin android-build` does.

```sh
./kotlin/gradlew -p java publishAllPublicationsToLocalBuildRepository
./kotlin/gradlew -p kotlin publishAllPublicationsToLocalBuildRepository
```

In the consuming project's `settings.gradle.kts`, add only the local repository you need. Preserve Gradle module metadata so targets and transitive dependencies resolve correctly.

```kotlin
dependencyResolutionManagement {
    repositories {
        maven { url = uri("/absolute/path/to/shortify-sdk/kotlin/build/repository") }
        maven { url = uri("/absolute/path/to/shortify-sdk/java/build/repository") }
        google()
        mavenCentral()
    }
}
```

Use the coordinates shown in [Kotlin](../kotlin/README.md) or [Java](../java/README.md). On a non-Apple host, `sh check.sh kotlin` builds the Android and JVM subset.

## Mobile checks

For [React Native](../examples/react-native/README.md) and [Flutter](../examples/flutter/README.md), use the [Link lab checklist](../examples/mobile.md). Both samples use this checkout and default to analytics off. Run `sh check.sh react-native` with Node 22.11+ and `sh check.sh flutter` with Flutter 3.50.4 from the root. These checks build the JS package and use the local Dart core for the plugin. The unit tests run without credentials. Use a dedicated test workspace for live attribution.

Try the [Android](../examples/android/README.md) and [iOS](../examples/ios/README.md) samples without credentials. Replace the example host, app identifiers and public client key only for your own integration. Check cold starts, resumed apps and fallback screens. Verify domain association on signed physical builds before launch.

```sh
# Install the sample and instrumentation tests on a dedicated Android emulator
sh check.sh kotlin android-build
ANDROID_SERIAL=emulator-5554 sh check.sh android

# Run native tests on a booted arm64 iPhone simulator
IOS_SIMULATOR=YOUR_SIMULATOR_UDID sh check.sh ios
```

## Reproduce CI

See [the checks workflow](../.github/workflows/checks.yml) for the runtime versions and [the packaging script](../ci/build.sh) for exact commands. For example, run `bash ci/build.sh npm` or, with `build` and `twine` installed, `bash ci/build.sh pypi`. Use a clean checkout. Output archives are placed under `dist` by registry. No check needs a publishing token.

## Mobile analytics checks

Use [automatic opens](mobile-analytics.md) on an enabled test app. The suite covers 25 operations in total, with 9 operations on mobile. Start without permission and confirm no requests. Grant once while visible and check for sequence 1, then rotate or switch scenes. Only a real return should advance the sequence. Restart after an offline open. Deny through another handle, restart again and confirm there are no further uploads. Verify the same installation, increasing sequence numbers, withdrawal during a request and separate test and live queues. The browser and server APIs have no app-open writer.

For KMP iOS, start in the SwiftUI app initializer with a saved grant, before UIKit connects the first scene. Test debug and optimized builds. Confirm the app opens, one foreground is accepted and repeated initialization adds nothing. Background, return and cold start again to check that the sequence continues. Withdraw, repeat the original startup call and relaunch with saved denial. The last two actions must leave the local ID empty and the receipt count unchanged.
