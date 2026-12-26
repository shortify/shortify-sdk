#!/usr/bin/env bash
# Verify that the Git format, version tag, package identity and linked product work together.
set -euo pipefail
version=$(cat VERSION)
temp=$(mktemp -d)
mkdir -p "$temp/consumer/Sources/Consumer"
git clone --quiet --bare --no-tags "$PWD" "$temp/shortify-sdk.git"
git -C "$temp/shortify-sdk.git" tag "v$version" "$(git rev-parse HEAD)"
cat > "$temp/consumer/Package.swift" <<EOF
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v12)],
    dependencies: [.package(url: "file://$temp/shortify-sdk.git", exact: "$version")],
    targets: [
        .executableTarget(name: "Consumer", dependencies: [
            .product(name: "Shortify", package: "shortify-sdk")
        ])
    ]
)
EOF
cat > "$temp/consumer/Sources/Consumer/main.swift" <<'EOF'
import Shortify
print("Linked", ShortLinks.self, DeepLinks.self)
EOF
swift run --package-path "$temp/consumer" --disable-dependency-cache Consumer
