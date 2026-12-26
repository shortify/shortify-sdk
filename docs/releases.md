# Releasing Shortify SDKs

The [checks workflow](../.github/workflows/checks.yml) tests pull requests and commits to `main` without release credentials. [Release SDKs](https://github.com/shortify/shortify-sdk/actions/workflows/release.yml) runs only when a maintainer explicitly starts it. No branch push, tag push or pull request publishes packages.

## Routine release

1. Run `python3 ci/version.py --bump 0.1.1` for a new version. Replace the release notes placeholders in both changelogs. Review the diff, run `sh check.sh contract`, then merge the candidate into `main`. The initial version is already prepared.
2. Start **Release SDKs** on `main` with the exact number from `VERSION` and target `verify`. Review the checks and artifacts. Confirm registry ownership, API compatibility, notices and signed mobile link behavior before publication.
3. Start it again on `main` with target `github`. Review the commit in the `release` environment. Approval creates `vX.Y.Z` for SwiftPM and Composer and `go/vX.Y.Z` for the Go submodule at the same commit. It also creates the GitHub release with a standalone Swift package and checksum. This is a public source release.
4. Select the new **tag** `vX.Y.Z` when starting the workflow for a specific registry. The CLI examples below also work when the web interface only lists branches. Each selected registry requires environment approval. Use `all` only when all seven registries are ready and none has this version.
5. Approve npm staging with 2FA and review the validated Maven deployment in [Central](https://central.sonatype.com/publishing/deployments). Verify fresh installs without credentials or local path overrides. Announce the packages that are available.

```sh
# From the SDK repository. These examples are separate actions.
version=$(cat VERSION)
gh workflow run release.yml --ref main -f version="$version" -f target=verify
# After review, request public Git tags
gh workflow run release.yml --ref main -f version="$version" -f target=github
# After the GitHub release exists, request one registry
gh workflow run release.yml --ref "v$version" -f version="$version" -f target=pypi
```

The gate checks the exact ref and commit, both tags, stable version and GitHub release. Each registry run checks out that release, rebuilds the selected suite and runs its tests. The tested npm, Python, Maven, NuGet and Ruby files travel between jobs as GitHub artifacts. Cargo and Dart publish from the same tagged source with their native tools.

## Publisher configuration

Use `shortify/shortify-sdk` and workflow filename `release.yml` when configuring trusted publishers. Use the matching environment below when supported. Keep credentials in that environment only. Keep repository and organization access restricted to the maintainers who need it.

| Target and environment | Package | One-time configuration |
| --- | --- | --- |
| `github` / `release` | SwiftPM, Go, PHP | Only the built-in GitHub token needs write access to create the source tags. [Submit the repository](https://packagist.org/packages/submit) once to Packagist as `shortify/sdk` and enable GitHub updates. |
| `maven` | `com.shortify:shortify` and `com.shortify:shortify-java` | Verify [namespace](https://central.sonatype.org/register/namespace/) access, [publisher eligibility](https://central.sonatype.org/publish/maven-central-publishing-limits/) and the [public signing key](https://central.sonatype.org/publish/requirements/gpg/). Add the four secrets below. |
| `npm` | `@shortify/sdk` | Control the `@shortify` scope and enable 2FA. For the first [staged upload](https://docs.npmjs.com/cli/v11/commands/npm-stage/) use the short-lived `NPM_BOOTSTRAP_TOKEN` secret with package creation rights. After approval, configure [trusted publishing](https://docs.npmjs.com/trusted-publishers/) for staging, remove the secret and revoke the token. |
| `pypi` | `shortify-sdk` | Configure a [pending PyPI trusted publisher](https://docs.pypi.org/trusted-publishers/creating-a-project-through-oidc/) for the initial release. The Python import is `shortify_sdk`. |
| `nuget` | `Shortify.Sdk` | Configure a [NuGet publishing policy](https://learn.microsoft.com/en-us/nuget/nuget-org/trusted-publishing) allowing this package ID. Set environment variable `NUGET_USER` to the publishing account's username. |
| `rubygems` | `shortify-sdk` | Set up a [pending RubyGems publisher](https://guides.rubygems.org/trusted-publishing/) and set `RUBYGEMS_OWNER` to the account's numeric owner ID for the first release. |
| `crates-io` | `shortify` | For the first upload use a short-lived `CRATES_IO_BOOTSTRAP_TOKEN` secret with permission to publish a new crate. Configure [trusted publishing](https://crates.io/docs/trusted-publishing) after creation, remove the secret and revoke the token. |
| `pub-dev` | `shortify` | [Publish the first version](https://dart.dev/tools/pub/publishing) from the checked-out release tag with `cd dart && dart pub publish` using a Google account. Transfer it to the verified publisher. Enable [automated publishing](https://dart.dev/tools/pub/automated-publishing) with tag pattern `v{{version}}`. Start subsequent releases from the version tag. |

### Maven Central

The build generates POMs, sources, API documentation, metadata and binaries for all six modules. A test job checks the archive and signs it with a disposable key. The approved `maven` job signs a fresh copy using the following environment secrets.

| Secret | Value |
| --- | --- |
| `MAVEN_CENTRAL_USERNAME` | [Portal token](https://central.sonatype.com/usertoken) username |
| `MAVEN_CENTRAL_PASSWORD` | Portal token password |
| `MAVEN_SIGNING_KEY` | ASCII-armored private signing key, with real line breaks |
| `MAVEN_SIGNING_PASSWORD` | Signing key passphrase |

The deployment uses the [Central Portal API](https://central.sonatype.org/publish/publish-portal-api/) with `USER_MANAGED`. The workflow stops after validation. Record the deployment ID, check the files and finish in the portal. Never paste a key into a workflow input, issue or build log.

## Recovering a partial release

Check which packages and tags already exist. If a network request timed out, inspect the registry first. Retry a missing package with its individual target from the same tag. Complete a pending npm or Central review instead of uploading another copy. If the code must change, prepare a new patch version. Leave existing tags and published packages intact.
