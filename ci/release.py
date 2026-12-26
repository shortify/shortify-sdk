"""Release checks run before any job that can create tags or contact a registry."""

import argparse
import hashlib
import json
import os
import subprocess
from pathlib import Path

from version import ROOT, VERSION, validate

REPOSITORY = "shortify/shortify-sdk"
REGISTRIES = ("npm", "pypi", "maven", "nuget", "rubygems", "crates-io", "pub-dev")
TARGETS = ("verify", "github", "all", "r2", *REGISTRIES)


def matrix(target):
    if target != "check" and target not in TARGETS:
        raise ValueError("Unknown release target")
    if target == "r2":
        target = "maven"
    # Swift can use the Intel pool. Kotlin/Native 2.5 requires an ARM64 Mac.
    # Rehearse and publish using the same pinned release toolchain.
    runners = {"swift": "xcode-27", "maven": "xcode-27"}
    if target == "check":
        runners = {"swift": "macos-26-intel", "maven": "macos-26"}
    suites = (target,) if target in REGISTRIES else ("swift", "go-php", *REGISTRIES)
    return {"include": [
        {"suite": suite, "os": runners.get(suite, "ubuntu-24.04")}
        for suite in suites
    ]}


def run(*args):
    return subprocess.check_output(args, text=True, cwd=ROOT).strip()


def check_context(target, version):
    validate(version)
    if version != VERSION or target not in TARGETS:
        raise ValueError(f"Select a supported target for VERSION {VERSION}")
    if os.environ["GITHUB_REPOSITORY"] != REPOSITORY or os.environ["GITHUB_EVENT_NAME"] != "workflow_dispatch":
        raise ValueError("Only an explicit dispatch on the SDK repository can release")
    ref = os.environ["GITHUB_REF"]
    expected = "refs/heads/main" if target in ("verify", "github") else f"refs/tags/v{version}"
    # A separate non-semver tooling tag can deliver a release whose original
    # workflow predates this registry. Never retag an existing SDK version.
    backfill = target == "r2" and ref == f"refs/tags/v-maven.{version}"
    if ref != expected and not backfill:
        raise ValueError(f"Select {expected} for {target}")
    sha = os.environ["GITHUB_SHA"]
    if run("git", "rev-parse", "HEAD") != sha:
        raise ValueError("Unexpected source commit")
    if target in ("verify", "github"):
        if run("gh", "api", f"repos/{REPOSITORY}/commits/main", "--jq", ".sha") != sha:
            raise ValueError("The main branch advanced. Review it and start a fresh run.")
    else:
        source = sha
        if backfill:
            source = run("git", "rev-parse", f"refs/tags/v{version}^{{commit}}")
            if run("git", "rev-parse", ref + "^{commit}") != sha:
                raise ValueError("Unexpected Maven tooling tag")
            run("git", "merge-base", "--is-ancestor", source, sha)
            changed = run("git", "diff", "--name-only", source, sha, "--",
                          "kotlin", "java", "ci/pom.gradle.kts", "VERSION",
                          ":(exclude)kotlin/README.md", ":(exclude)java/README.md")
            if changed:
                raise ValueError("Maven build inputs differ from the release")
        for tag in (f"v{version}", f"go/v{version}"):
            if run("git", "rev-parse", f"refs/tags/{tag}^{{commit}}") != source:
                raise ValueError(f"Tag {tag} does not resolve to {source}")
        info = json.loads(run("gh", "api", f"repos/{REPOSITORY}/releases/tags/v{version}"))
        if info["draft"] or info["prerelease"] or info["tag_name"] != f"v{version}":
            raise ValueError("Complete the GitHub release before publishing packages")
    return sha


def swift_asset(version):
    archive = ROOT / "dist" / "swift" / f"Shortify-{version}.zip"
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if archive.with_suffix(".zip.sha256").read_text().strip() != f"{digest}  {archive.name}":
        raise ValueError("Swift archive checksum mismatch")
    return archive


def create_release(version):
    # Check again after approval. Never force an existing tag or edit a release.
    sha = check_context("github", version)
    tag = f"v{version}"
    refs = [f"refs/tags/{tag}", f"refs/tags/go/{tag}"]
    tags = run("git", "for-each-ref", "--format=%(objectname) %(refname)", "refs/tags")
    current = {ref: commit for commit, ref in (line.split() for line in tags.splitlines())}
    missing = []
    for ref in refs:
        prior = current.get(ref)
        if prior and prior != sha:
            raise ValueError(f"{ref} already points at a different object")
        if not prior:
            missing.append(f"{sha}:{ref}")
    swift = swift_asset(version)
    if missing:
        subprocess.run([
            "git", "-c", "credential.helper=", "-c", "credential.helper=!gh auth git-credential",
            "push", "--atomic", "origin", *missing,
        ], check=True, cwd=ROOT)
    changes = (ROOT / "CHANGELOG.md").read_text().split(f"## {version}\n", 1)[1].split("\n## ", 1)[0].strip()
    changes = changes.replace("](docs/", f"](https://github.com/{REPOSITORY}/blob/{tag}/docs/")
    notes = changes + "\n\nThis release tags the SDK source. Registry packages are published separately.\n"
    subprocess.run(["gh", "release", "create", tag, str(swift), str(swift) + ".sha256",
                    "--repo", REPOSITORY, "--verify-tag",
                    "--title", f"Shortify SDKs {version}", "--notes-file", "-"],
                   input=notes, text=True, check=True, cwd=ROOT)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a") as summary:
        summary.write(f"Created [{tag}](https://github.com/{REPOSITORY}/releases/tag/{tag}) and `go/{tag}`. "
                      "Select this tag in **Release SDKs** to publish individual registries.\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["matrix", "check", "create"])
    parser.add_argument("target", choices=("check", *TARGETS))
    parser.add_argument("version", nargs="?")
    args = parser.parse_args()
    if args.mode == "matrix":
        print(json.dumps(matrix(args.target), separators=(",", ":")))
    elif args.mode == "create" and args.target == "github":
        create_release(args.version)
    elif args.mode == "check":
        print("Verified", args.target, check_context(args.target, args.version))
    else:
        parser.error("Tag creation requires the github target")
