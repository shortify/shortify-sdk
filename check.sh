#!/bin/sh
# Usage: sh check.sh [contract|javascript|kotlin|android|ios|java|swift|...]
# Multiple SDKs may be selected. SDKs build independently of pnpm.
set -eu
cd "$(dirname "$0")"
if [ "$#" -eq 0 ]; then set -- contract; fi
for sdk do
    echo "Checking Shortify $sdk"
    case "$sdk" in
        contract)
            python3 ci/version.py
            node contract/spec.mjs
            node contract/guides.mjs
            ;;
        javascript) (cd javascript && npm test) ;;
        python) (cd python && PYTHONPATH=src node ../contract/run.mjs server python3 -m unittest discover -s tests) ;;
        go) (cd go && go vet ./... && node ../contract/run.mjs server go test -race -count=1 ./...) ;;
        rust) (cd rust && cargo fmt --check && cargo clippy --locked --all-targets -- -D warnings &&
            node ../contract/run.mjs server cargo test --locked) ;;
        php) (cd php && php -l src/Shortify.php && node ../contract/run.mjs server php tests/contract.php) ;;
        ruby) (cd ruby && node ../contract/run.mjs server ruby -Ilib test/contract_test.rb) ;;
        dotnet) (cd dotnet && node ../contract/run.mjs server dotnet run --project Tests &&
            dotnet pack Shortify --no-restore) ;;
        dart) (cd dart && dart pub get && dart format --output=none --set-exit-if-changed lib test &&
            dart analyze --fatal-infos && node ../contract/run.mjs mobile dart run test/contract.dart) ;;
        flutter)
            (cd flutter
             # Use the sibling core while developing an unreleased pair.
             if [ ! -f pubspec_overrides.yaml ]; then
                 trap 'rm -f pubspec_overrides.yaml' EXIT
                 printf 'dependency_overrides:\n  shortify:\n    path: ../dart\n' > pubspec_overrides.yaml
             fi
             flutter pub get && flutter analyze && flutter test)
            (cd examples/flutter && flutter pub get && flutter analyze && flutter test)
            ;;
        react-native)
            (cd javascript && npm ci --ignore-scripts --no-audit --no-fund && npm run build)
            (cd examples/react-native && npm ci --ignore-scripts --install-links --no-audit --no-fund &&
                ./node_modules/.bin/tsc --noEmit && npm test -- --runInBand)
            ;;
        java) (cd java && node ../contract/run.mjs server ../kotlin/gradlew test publishAllPublicationsToLocalBuildRepository) ;;
        swift) node contract/run.mjs mobile swift test -Xswiftc -strict-concurrency=complete ;;
        kotlin)
            (cd kotlin
             if [ "$(uname -s)" = Darwin ]; then
                # simctl passes only SIMCTL_CHILD_* variables to the test process.
                # Check Darwin traffic separately so JVM requests cannot mask a missing fixture.
                node ../contract/run.mjs mobile sh -c '
                    export SIMCTL_CHILD_SHORTIFY_MOCK_URL="$SHORTIFY_MOCK_URL"
                    exec ./gradlew iosSimulatorArm64Test --rerun
                '
                node ../contract/run.mjs all ./gradlew jvmTest assembleAndroidMain testAndroidHostTest \
                    publishAllPublicationsToLocalBuildRepository
             else
                node ../contract/run.mjs all ./gradlew jvmTest assembleAndroidMain testAndroidHostTest \
                    publishKotlinMultiplatformPublicationToLocalBuildRepository \
                    publishJvmPublicationToLocalBuildRepository publishAndroidPublicationToLocalBuildRepository
             fi)
            ;;
        android-build) (cd examples/android && ../../kotlin/gradlew -PshortifyLocal assembleDebug assembleDebugAndroidTest) ;;
        android) node contract/run.mjs mobile sh examples/android/check-device.sh ;;
        ios)
            : "${IOS_SIMULATOR:?Set IOS_SIMULATOR to a booted arm64 simulator UDID}"
            (cd kotlin && ./gradlew linkDebugTestIosSimulatorArm64 &&
                node ../contract/run.mjs mobile sh -c 'export SIMCTL_CHILD_SHORTIFY_MOCK_URL="$SHORTIFY_MOCK_URL"
                    exec xcrun simctl spawn "$IOS_SIMULATOR" "$PWD/build/bin/iosSimulatorArm64/debugTest/test.kexe"')
            (cd swift && node ../contract/run.mjs mobile sh -c 'export TEST_RUNNER_SHORTIFY_MOCK_URL="$SHORTIFY_MOCK_URL"
                exec xcodebuild test -scheme Shortify -destination "platform=iOS Simulator,id=$IOS_SIMULATOR" -parallel-testing-enabled NO')
            ;;
        *) echo "Unknown SDK check: $sdk" >&2; exit 2 ;;
    esac
done
