#!/bin/sh
# Use a dedicated test emulator. Avoid changing any existing reverse mappings.
set -eu
: "${ANDROID_SERIAL:?Set ANDROID_SERIAL to the target emulator ID}"
: "${SHORTIFY_MOCK_URL:?Run through the SDK mobile contract harness}"
case "$ANDROID_SERIAL" in emulator-*) ;; *) echo "Use an Android emulator" >&2; exit 1;; esac
cd "$(dirname "$0")"
port="${SHORTIFY_MOCK_URL##*:}"
adb -s "$ANDROID_SERIAL" reverse --no-rebind "tcp:$port" "tcp:$port"
trap 'adb -s "$ANDROID_SERIAL" reverse --remove "tcp:$port"' EXIT
adb -s "$ANDROID_SERIAL" install -r build/outputs/apk/debug/shortify-example-debug.apk
adb -s "$ANDROID_SERIAL" install -r build/outputs/apk/androidTest/debug/shortify-example-debug-androidTest.apk
set --
expected=3
if [ -n "${SHORTIFY_PLAY_ID:-}" ]; then
    case "$SHORTIFY_PLAY_ID" in *[!a-f0-9-]*) exit 2;; esac
    set -- -e class 'com.shortify.example.ContractTest#mobileContract' -e shortifyPlayId "$SHORTIFY_PLAY_ID"
    expected=1
fi
result="$(adb -s "$ANDROID_SERIAL" shell am instrument -w -e shortifyMockUrl "$SHORTIFY_MOCK_URL" "$@" \
    com.shortify.example.test/androidx.test.runner.AndroidJUnitRunner)"
printf '%s\n' "$result"
printf '%s\n' "$result" | grep -Eq "OK \\($expected tests?\\)"
