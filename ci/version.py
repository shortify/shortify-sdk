"""Keep registry metadata, transmitted SDK versions and installation examples together."""

import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VERSION = (ROOT / "VERSION").read_text().strip()
# Only touch release coordinates, never an unrelated dependency or the OpenAPI version.
MARKERS = {
    "javascript/package.json": '"version": "{}"',
    "javascript/src/http.ts": '"x-shortify-sdk-version": "{}"',
    "python/pyproject.toml": 'version = "{}"',
    "python/src/shortify_sdk/_http.py": '"x-shortify-sdk-version": "{}"',
    "ruby/shortify-sdk.gemspec": 'spec.version = "{}"',
    "ruby/lib/shortify.rb": '"X-Shortify-Sdk-Version" => "{}"',
    "php/src/Shortify.php": "X-Shortify-Sdk-Version: {}",
    "rust/Cargo.toml": 'version = "{}"',
    "rust/Cargo.lock": 'name = "shortify"\nversion = "{}"',
    "rust/src/lib.rs": 'env!("CARGO_PKG_VERSION")',
    "go/shortify.go": '"X-Shortify-Sdk-Version", "{}"',
    "dart/pubspec.yaml": "version: {}",
    "flutter/pubspec.yaml": "version: {}",
    "dart/lib/src/http.dart": "'x-shortify-sdk-version', '{}'",
    "dotnet/Shortify/Shortify.csproj": "<Version>{}</Version>",
    "dotnet/Shortify/ShortifyClient.cs": '"X-Shortify-Sdk-Version", "{}"',
    "swift/Sources/Shortify/Transport.swift": '"{}", forHTTPHeaderField: "x-shortify-sdk-version"',
    "java/build.gradle.kts": 'version = "{}"',
    "java/src/main/java/com/shortify/sdk/Shortify.java": '"x-shortify-sdk-version", "{}"',
    "kotlin/build.gradle.kts": 'version = "{}"',
    "kotlin/src/commonMain/kotlin/com/shortify/sdk/Transport.kt": '"x-shortify-sdk-version", "{}"',
    "examples/android/build.gradle.kts": 'com.shortify:shortify:{}"',
    "examples/flutter/android/app/build.gradle.kts": 'com.shortify:shortify:{}"',
    "examples/react-native/android/app/build.gradle": 'com.shortify:shortify:{}"',
    "examples/react-native/ios/Podfile.lock": 'ShortifyOpens ({}):',
    "examples/react-native/package-lock.json": '"node_modules/@shortify/sdk": {{\n      "version": "{}"',
    "contract/run.mjs": 'headers["x-shortify-sdk-version"], "{}"',
    "kotlin/README.md": 'com.shortify:shortify:{}"',
    "java/README.md": 'com.shortify:shortify-java:{}"',
    "swift/README.md": 'from: "{}"',
    "go/README.md": 'shortify-sdk/go@v{}',
    "rust/README.md": 'shortify = "{}"',
}


def validate(version):
    if not re.fullmatch(r"(?:0|1)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", version):
        raise ValueError("Expected a stable major.minor.patch version. Go v2+ needs a new module path.")


def sync(next_version=None):
    validate(VERSION)
    target = next_version or VERSION
    validate(target)
    if next_version and tuple(map(int, target.split("."))) <= tuple(map(int, VERSION.split("."))):
        raise ValueError("The release version must increase")
    pending = {}
    for filename, pattern in MARKERS.items():
        path = ROOT / filename
        original = path.read_text()
        expected = pattern.format(VERSION)
        if expected not in original:
            raise ValueError(f"Review {filename}, expected {expected!r}")
        pending[path] = original.replace(expected, pattern.format(target))
    plugin = ROOT / "flutter/pubspec.yaml"
    dependency = f"shortify: ^{VERSION}"
    if dependency not in pending[plugin]:
        raise ValueError("Check the Flutter adapter's Dart SDK dependency")
    pending[plugin] = pending[plugin].replace(dependency, f"shortify: ^{target}")
    lock = ROOT / "examples/flutter/pubspec.lock"
    content = lock.read_text()
    for name in ["shortify", "shortify_flutter"]:
        pattern = rf'(?m)(^  {name}:\n(?:    [^\n]*\n)*?    version: "){re.escape(VERSION)}"'
        content, count = re.subn(pattern, rf'\g<1>{target}"', content)
        if count != 1:
            raise ValueError(f"Check {name} in {lock.name}")
    pending[lock] = content
    # Keep dependency versions in lockfiles untouched.
    lock = ROOT / "javascript/package-lock.json"
    original = lock.read_text()
    marker = f'"version": "{VERSION}"'
    header, separator, deps = original.partition('"node_modules/typescript"')
    if not separator or header.count(marker) != 2:
        raise ValueError("Check both project versions in javascript/package-lock.json")
    pending[lock] = header.replace(marker, f'"version": "{target}"') + separator + deps
    for filename in ["README.md", "java/README.md", "docs/maven.md", "flutter/README.md", "docs/mobile-analytics.md"]:
        path = ROOT / filename
        pending[path] = pending.get(path, path.read_text()).replace(VERSION, target)
    for filename in ["CHANGELOG.md", "dart/CHANGELOG.md", "flutter/CHANGELOG.md"]:
        path = ROOT / filename
        original = path.read_text()
        if f"## {VERSION}\n" not in original:
            raise ValueError(f"Missing version heading in {filename}")
        if next_version:
            original = original.replace(f"## {VERSION}\n", f"## {target}\n\n<!-- release notes -->\n\n## {VERSION}\n", 1)
        elif "<!-- release notes -->" in original:
            raise ValueError(f"Finish the release notes in {filename}")
        pending[path] = original
    if next_version:
        pending[ROOT / "VERSION"] = target + "\n"
        for path, content in pending.items():
            path.write_text(content)
        print("Update the repository, Dart and Flutter changelogs before running the checks.")
    print(f"Shortify {target} across 11 SDKs")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bump", help="Prepare a new stable SDK version")
    sync(parser.parse_args().bump)
