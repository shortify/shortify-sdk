# Releasing Shortify SDKs

The [checks workflow](../.github/workflows/checks.yml) tests pull requests and commits to `main` without release credentials. [Release SDKs](https://github.com/shortify/shortify-sdk/actions/workflows/release.yml) runs only when a maintainer explicitly starts it. No branch push, tag push or pull request publishes packages.

## Routine release

1. Run `python3 ci/version.py --bump 0.2.2` for a new version. Replace the release notes placeholders in the root, Dart and Flutter changelogs. Review the diff, run `sh check.sh contract`, then merge the candidate into `main`. After the bump, build the JavaScript SDK and run `npm ci --install-links` in `examples/react-native`. Run `pod install` in its `ios` directory, check the `ShortifyOpens` checksum and verify with `pod install --deployment` before committing the lockfile.
2. Start **Release SDKs** on `main` with the exact number from `VERSION` and target `verify`. Review the checks and artifacts. Confirm registry ownership, API compatibility, notices and signed mobile link behavior before publication.
3. Start it again on `main` with target `github`. Review the commit in the `release` environment. Approval creates `vX.Y.Z` for SwiftPM and Composer and `go/vX.Y.Z` for the Go submodule at the same commit. It also creates the GitHub release with a standalone Swift package and checksum. This is a public source release.
4. Select the new **tag** `vX.Y.Z` when starting the workflow for a specific registry. The CLI examples below also work when the web interface only lists branches. Each selected registry requires environment approval. For the first release, select individual targets and follow the [first release checklist](#first-release-checklist). Use `all` only for later releases when all seven registries are ready and none has this version.
5. Approve npm staging with 2FA. Check the R2 job and the [Gradle and Maven installations](maven.md). Verify fresh installs without credentials or local path overrides. Announce the packages that are available.

```sh
# From the SDK repository. These examples are separate actions.
version=$(cat VERSION)
gh workflow run release.yml --ref main -f version="$version" -f target=verify
# After review, request public Git tags
gh workflow run release.yml --ref main -f version="$version" -f target=github
# After the GitHub release exists, request one registry
gh workflow run release.yml --ref "v$version" -f version="$version" -f target=r2
```

The gate checks the exact ref and commit, both tags, stable version and GitHub release. Each registry run checks out that release, rebuilds the selected suite and runs its tests. The tested npm, Python, Maven, NuGet and Ruby files travel between jobs as GitHub artifacts. Cargo and Dart publish from the same tagged source with their native tools.

## Publisher configuration

For GitHub trusted publishers use owner `shortify`, repository `shortify-sdk` and workflow filename `release.yml`. Bind each publisher to the environment below when supported. Store secrets only in the corresponding approval-protected environment. Check the owner and repository ID again if a repository is ever transferred or recreated.

| Target and environment | Package | One-time configuration |
| --- | --- | --- |
| `github` / `release` | SwiftPM, Go, PHP | Only the built-in GitHub token needs write access to create the source tags. [Submit the repository](https://packagist.org/packages/submit) once to Packagist as `shortify/sdk` and enable GitHub updates. |
| `r2` / `maven` | `com.shortify:shortify` and `com.shortify:shortify-java` | Use the [Shortify Maven repository](#shortify-maven-repository). Included in `all`. |
| `maven` / `maven` | Optional Sonatype Central submission, excluded from `all` | Verify [namespace](https://central.sonatype.org/register/namespace/) access, [publisher eligibility](https://central.sonatype.org/publish/maven-central-publishing-limits/) and the [public signing key](https://central.sonatype.org/publish/requirements/gpg/). Add the four secrets below. |
| `npm` | `@shortify/sdk` | Control the `@shortify` scope and enable 2FA. For the first [staged upload](https://docs.npmjs.com/cli/v11/commands/npm-stage/) use the short-lived `NPM_BOOTSTRAP_TOKEN` secret with package creation rights. Limit the token to staging in the `@shortify` scope and keep 2FA bypass disabled. |
| `pypi` | `shortify-sdk` | Configure a [pending PyPI trusted publisher](https://docs.pypi.org/trusted-publishers/creating-a-project-through-oidc/) for the initial release. The Python import is `shortify_sdk`. |
| `nuget` | `Shortify.Sdk` | Configure a [NuGet publishing policy](https://learn.microsoft.com/en-us/nuget/nuget-org/trusted-publishing) allowing this package ID. Set environment variable `NUGET_USER` to the publishing account's username. |
| `rubygems` | `shortify-sdk` | Set up a [pending RubyGems publisher](https://guides.rubygems.org/trusted-publishing/) and set `RUBYGEMS_OWNER` to the account's numeric owner ID for the first release. |
| `crates-io` | `shortify` | For the first upload use a short-lived `CRATES_IO_BOOTSTRAP_TOKEN` secret with permission to publish a new crate. Configure [trusted publishing](https://crates.io/docs/trusted-publishing) after creation, remove the secret and revoke the token. |
| `pub-dev` | `shortify` | [Publish the first version](https://dart.dev/tools/pub/publishing) from the checked-out release tag with `cd dart && dart pub publish` using a Google account. Transfer it to the verified publisher. Configure [automated publishing](https://dart.dev/tools/pub/automated-publishing) for subsequent releases as described below. |

### Mobile adapters

The npm tarball ships the React Native entry point and its Android and iOS storage module. Check a fresh install with native autolinking. The Flutter adapter is distributed from the `flutter` path on the release tag and uses the published `shortify` core. Verify both after pub.dev indexes the release. The adapter has no independent registry credential. Run `sh check.sh react-native flutter` and the [foreground checks](mobile-analytics.md) before tagging.

### First release checklist

After both source tags exist, check that SwiftPM resolves the root tag, Go resolves the submodule tag and Packagist lists the stable version. Each registry has an independent approval. A pending approval for one registry does not block the others.

- Confirm that **PyPI** and **RubyGems** list the pending publishers and that the **NuGet** policy is active. A pending publisher does not reserve a package name. After the first upload, verify ownership and the continuing publisher permissions.
- **npm** requires a separate approval. Review and approve the staged version with 2FA. Remove `NPM_BOOTSTRAP_TOKEN` from GitHub and revoke it on npm. Configure [trusted publishing](https://docs.npmjs.com/trusted-publishers/) for `npm stage publish` only, close enough to the next release to complete its first use within two days. The job uses token authentication whenever the secret exists.
- **crates.io** supports OpenID Connect (OIDC) after the first release. Enable trusted publishing for the crate and the `crates-io` environment. Revoke the new-crate token and delete `CRATES_IO_BOOTSTRAP_TOKEN` from GitHub so the job uses OIDC.
- **pub.dev** requires an interactive first upload from a clean checkout of the release tag. After the transfer, open the package’s **Admin** page and select GitHub Actions. Set the repository to `shortify/shortify-sdk`, the tag pattern to `v{{version}}` and the required environment to `pub-dev`. Check **Enable publishing from `workflow_dispatch` events**. Leave push events disabled. A tag selected in **Run workflow** is a manual dispatch, even when it points to a release. Start the `pub-dev` job with the **next** version’s tag.
- **Shortify Maven** uses the `r2` target. Keep the repository publicly readable and restrict publishing to the protected environment.
- **Maven Central** is an optional, separate target and requires a suitable publishing plan. Check that the public certificate is retrievable by its signing key ID before starting the job.

### Shortify Maven repository

Use the **Release SDKs** workflow on `vX.Y.Z`, target **r2**. This runs the Java, KMP and Android suites, rehearses signing offline and waits for review of the `maven` environment. The job signs the tested files, checks the public identity, uploads to Cloudflare R2 and compares public downloads with the build. A separate job installs the Java client using a clean Maven repository and compares the loaded JAR with the public download. To repeat just that check, run **Verify public Maven installation** on a ref containing the workflow and the published `VERSION`. It requires no release credentials and writes nothing to R2.

- Set up the Standard bucket `shortify-maven` with `maven.shortify.com` as a public HTTPS custom domain. Keep the development URL disabled. Allow anonymous GET and HEAD under `/com/shortify/` without browser challenges. Use origin cache headers for `maven-metadata.xml` and its sidecars.
- In the protected `maven` environment set the variable `R2_ACCOUNT_ID` and secrets `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`. Generate **Object Read & Write** credentials for this bucket only. Rotate before expiry, and revoke the old token after verification. The signed bundle uses `MAVEN_SIGNING_KEY` and `MAVEN_SIGNING_PASSWORD` from the same environment. Update [the public certificate](../ci/release-public.asc) and pinned fingerprint in `ci/r2.py` when changing the primary key.
- Publication uses create-only writes for versioned files. A repeat run accepts identical files and valid existing signatures. A mismatch stops the run. Release a new patch to change published bytes. Only the per-module indexes and their checksums are refreshed. Allow one publication at a time.
- After publication run `bash ci/maven_consumer.sh` with Maven and JDK 17+ and `./kotlin/gradlew -p examples/android assembleDebug` with the [Android prerequisites](testing.md#gradle). Test a KMP project with the [public coordinates](maven.md#kotlin-multiplatform).
- For an existing stable release whose original workflow predates R2, use a separate tooling tag `v-maven.X.Y.Z` on a reviewed descendant with unchanged Maven build inputs. Select only `r2`. Compare the 33 files against the original GitHub release build before approval. Keep both source tags unchanged.

### Optional Maven Central submission

The `maven` target submits to Sonatype. It is independent of R2 and must be selected explicitly. Verify eligibility first.

The build generates POMs, sources, API documentation, metadata and binaries for all six modules. A test job checks the archive and signs it with a disposable key. The approved `maven` job signs a fresh copy using the following environment secrets.

| Secret | Value |
| --- | --- |
| `MAVEN_CENTRAL_USERNAME` | [Portal token](https://central.sonatype.com/usertoken) username |
| `MAVEN_CENTRAL_PASSWORD` | Portal token password |
| `MAVEN_SIGNING_KEY` | ASCII-armored secret signing subkey with real line breaks. Keep the primary key offline |
| `MAVEN_SIGNING_PASSWORD` | Signing key passphrase |

Use a dedicated signing subkey and keep an encrypted backup, a revocation certificate and the passphrase in secure storage. Keep the passphrase separate from the backup. Test a signature against the public key retrieved from a [Central-supported keyserver](https://central.sonatype.org/publish/requirements/gpg/). Record renewal dates for the Portal token and signing key in private operations documentation.

The deployment uses the [Central Portal API](https://central.sonatype.org/publish/publish-portal-api/) with `USER_MANAGED`. The workflow stops after validation. Record the deployment ID, check the files and finish in the portal. Never paste a key into a workflow input, issue or build log.

## Recovering a partial release

Check which packages and tags already exist. If a network request timed out, inspect the registry first. Retry a missing package with its individual target from the same tag. Complete a pending npm or Central review instead of uploading another copy. If the code must change, prepare a new patch version. Leave existing tags and published packages intact.
