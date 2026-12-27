#!/usr/bin/env bash
# No publishing credentials. Each matrix job has a fresh checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat VERSION)
mkdir -p "dist/$1"
case "$1" in
  npm)
    (cd javascript && npm ci --ignore-scripts --no-audit --no-fund)
    sh check.sh javascript
    (cd javascript && npm pack --ignore-scripts --pack-destination ../dist/npm)
    project=$(mktemp -d)
    npm install --prefix "$project" --ignore-scripts --offline --no-audit --no-fund "$PWD/dist/npm/shortify-sdk-$version.tgz"
    (cd "$project" && node --input-type=module -e '
      import { Shortify } from "@shortify/sdk"
      import { shortLinks } from "@shortify/sdk/browser"
      import { deepLinks, initialize } from "@shortify/sdk/native"
      if (![Shortify, shortLinks, deepLinks, initialize].every(f => typeof f === "function")) process.exit(1)
    ' && node -e 'if (!require("@shortify/sdk").Shortify || !require("@shortify/sdk/native").initialize) process.exit(1)
      require.resolve("@shortify/sdk/react-native")
      const dir = "./node_modules/@shortify/sdk/"
      for (const path of ["ShortifyOpens.podspec", "ios/ShortifyOpens.m", "ios/PrivacyInfo.xcprivacy",
          "android/src/main/java/com/shortify/opens/ShortifyOpensPackage.java"]) {
        require("node:fs").accessSync(dir + path)
      }')
    ;;
  pypi)
    sh check.sh python
    python -m build --outdir "$PWD/dist/pypi" python
    python -m twine check --strict dist/pypi/*
    project=$(mktemp -d)
    python -m venv "$project"
    "$project/bin/python" -m pip install --no-index dist/pypi/*.whl
    "$project/bin/python" -I -c 'from shortify_sdk import Shortify, ShortifyError; from importlib.resources import files; assert files("shortify_sdk").joinpath("py.typed").is_file()'
    ;;
  nuget)
    sh check.sh dotnet
    cp "dotnet/Shortify/bin/Release/Shortify.Sdk.$version.nupkg" dist/nuget/
    project=$(mktemp -d)
    dotnet new console --name Consumer --output "$project" --framework net8.0 --no-restore
    dotnet add "$project/Consumer.csproj" package Shortify.Sdk --version "$version" --source "$PWD/dist/nuget"
    echo 'Console.WriteLine(typeof(Shortify.ShortifyClient));' > "$project/Program.cs"
    dotnet run --project "$project" --no-restore
    ;;
  rubygems)
    sh check.sh ruby
    (cd ruby && gem build shortify-sdk.gemspec --output "../dist/rubygems/shortify-sdk-$version.gem")
    project=$(mktemp -d)
    gem install --local --no-document --install-dir "$project" dist/rubygems/*.gem
    GEM_HOME="$project" ruby -e 'require "shortify"; puts Shortify::Client'
    ;;
  crates-io)
    sh check.sh rust
    (cd rust && cargo package --locked)
    cp "rust/target/package/shortify-$version.crate" dist/crates-io/
    ;;
  pub-dev)
    sh check.sh dart
    (cd dart && dart pub publish --dry-run)
    ;;
  maven)
    sh check.sh java kotlin android-build
    python3 ci/central.py stage
    ;;
  swift)
    sh check.sh swift
    bash ci/swift_consumer.sh
    python3 ci/swift_package.py
    project=$(mktemp -d)
    unzip -q "dist/swift/Shortify-$version.zip" -d "$project"
    swift build --package-path "$project/Shortify"
    xcodebuild -project examples/ios/ShortifyExample.xcodeproj -scheme ShortifyExample \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$RUNNER_TEMP/ios-sdk" \
      CODE_SIGNING_ALLOWED=NO build
    ;;
  go-php)
    sh check.sh go php
    composer validate --strict --no-interaction
    composer install --no-plugins --no-scripts --no-interaction
    php -r 'require "vendor/autoload.php"; exit(class_exists("Shortify\\Client") ? 0 : 1);'
    ;;
  *) echo "Unknown SDK suite: $1" >&2; exit 2 ;;
esac
