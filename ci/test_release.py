"""Verify the safe and failure paths without GitHub credentials or outgoing requests."""

import json
import os
import plistlib
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import call, patch
from zipfile import ZipFile

import central
import release
import swift_package
from version import VERSION


class Gates(unittest.TestCase):
    def setUp(self):
        self.sha = "a" * 40
        self.tag = "v" + VERSION
        env = patch.dict(os.environ, {
            "GITHUB_REPOSITORY": release.REPOSITORY,
            "GITHUB_REF": "refs/heads/main",
            "GITHUB_EVENT_NAME": "workflow_dispatch",
            "GITHUB_SHA": self.sha,
        })
        env.start()
        self.addCleanup(env.stop)

    def test_suites(self):
        all_suites = [entry["suite"] for entry in release.matrix("verify")["include"]]
        self.assertEqual(set(all_suites), {"go-php", "swift", *release.REGISTRIES})
        for registry in release.REGISTRIES:
            self.assertEqual(len(release.matrix(registry)["include"]), 1)
        with self.assertRaises(ValueError):
            release.matrix("unknown")

    def test_standalone_checks_keep_all_suites_and_isolate_release_runners(self):
        checks = {job["suite"]: job["os"] for job in release.matrix("check")["include"]}
        verify = {job["suite"]: job["os"] for job in release.matrix("verify")["include"]}
        self.assertEqual(checks, {**verify, "swift": "macos-26-intel", "maven": "macos-26"})
        for target in ("verify", "github", "all", "maven", "r2"):
            for job in release.matrix(target)["include"]:
                if job["suite"] in ("swift", "maven"):
                    self.assertEqual(job["os"], "xcode-27")
        with self.assertRaises(ValueError):
            release.check_context("check", VERSION)

    def test_branch_cannot_publish_or_use_a_different_version(self):
        for target in release.REGISTRIES + ("all",):
            with self.assertRaises(ValueError):
                release.check_context(target, VERSION)
        for bad in ("01.2.3", "v" + VERSION, VERSION + "-beta", "1.0.0\n", "2.0.0", VERSION + "1"):
            with self.assertRaises(ValueError):
                release.check_context("github", bad)

    @patch("release.run")
    def test_repository_and_dispatch(self, run):
        for key, value in (("GITHUB_REPOSITORY", "untrusted/fork"), ("GITHUB_EVENT_NAME", "pull_request"),
                           ("GITHUB_REF", "refs/heads/feature")):
            with patch.dict(os.environ, {key: value}), self.assertRaises(ValueError):
                release.check_context("github", VERSION)
        run.assert_not_called()

    @patch("release.run")
    def test_main_must_be_current(self, run):
        run.side_effect = [self.sha, "b" * 40]
        with self.assertRaisesRegex(ValueError, "advanced"):
            release.check_context("github", VERSION)

    @patch("release.run")
    def test_tags_and_release_must_agree(self, run):
        os.environ["GITHUB_REF"] = "refs/tags/" + self.tag
        run.side_effect = [self.sha, self.sha, "b" * 40]
        with self.assertRaisesRegex(ValueError, "does not resolve"):
            release.check_context("all", VERSION)
        for draft in (True, False):
            info = {"tag_name": self.tag, "draft": draft, "prerelease": False}
            run.side_effect = [self.sha, self.sha, self.sha, json.dumps(info)]
            if draft:
                with self.assertRaisesRegex(ValueError, "Complete"):
                    release.check_context("all", VERSION)
            else:
                self.assertEqual(release.check_context("all", VERSION), self.sha)

    def test_swift_download_includes_privacy_resource(self):
        with TemporaryDirectory() as temp:
            swift_package.package(Path(temp))
            with ZipFile(Path(temp) / f"Shortify-{VERSION}.zip") as bundle:
                self.assertIn(b'process("PrivacyInfo.xcprivacy")', bundle.read("Shortify/Package.swift"))
                manifest = plistlib.loads(bundle.read("Shortify/Sources/Shortify/PrivacyInfo.xcprivacy"))
                self.assertIs(manifest["NSPrivacyTracking"], False)
                self.assertTrue(manifest["NSPrivacyCollectedDataTypes"])

    def test_reject_mismatched_swift_download(self):
        with TemporaryDirectory() as temp, patch("release.ROOT", Path(temp)):
            folder = Path(temp) / "dist" / "swift"
            folder.mkdir(parents=True)
            path = folder / f"Shortify-{VERSION}.zip"
            path.write_bytes(b"corrupt")
            path.with_suffix(".zip.sha256").write_text("wrong")
            with self.assertRaisesRegex(ValueError, "checksum"):
                release.swift_asset(VERSION)

    @patch("release.swift_asset", return_value=Path("Shortify.zip"))
    @patch("release.subprocess.run")
    @patch("release.run")
    def test_both_tags_are_pushed_atomically_and_never_forced(self, run, command, asset):
        run.side_effect = [self.sha, self.sha, f"{'b' * 40} refs/tags/{self.tag}"]
        with self.assertRaisesRegex(ValueError, "already points"):
            release.create_release(VERSION)
        command.assert_not_called()
        with TemporaryDirectory() as folder:
            os.environ["GITHUB_STEP_SUMMARY"] = str(Path(folder) / "summary.md")
            run.side_effect = [self.sha, self.sha, ""]
            release.create_release(VERSION)
        args = command.call_args_list[0].args[0]
        self.assertIn("--atomic", args)
        self.assertNotIn("--force", args)
        self.assertIn(f"{self.sha}:refs/tags/go/{self.tag}", args)
        self.assertIn(f"{self.sha}:refs/tags/{self.tag}", args)
        self.assertIn("--verify-tag", command.call_args_list[1].args[0])


class Central(unittest.TestCase):
    def setUp(self):
        # Simulated portal states must not look like real deployment logs.
        self.enterContext(patch("builtins.print"))

    @patch("central.request")
    def test_manual_staging_only(self, request):
        identifier = "42345678-1234-4123-a987-123456789abc"
        request.side_effect = [identifier, '{"deploymentState": "VALIDATED"}']
        with TemporaryDirectory() as directory:
            bundle = Path(directory) / "sdk.zip"
            bundle.write_bytes(b"test bundle")
            central.upload(bundle, "example")
        self.assertEqual(request.call_count, 2)
        path, _, payload, mime = request.call_args_list[0].args
        self.assertIn("publishingType=USER_MANAGED", path)
        self.assertIn(b'name="bundle"; filename="sdk.zip"', payload)
        self.assertTrue(mime.startswith("multipart/form-data"))
        self.assertEqual(request.call_args_list[1], call("status?id=" + identifier, "example"))

    @patch("central.request")
    def test_failed_validation_stops(self, request):
        request.side_effect = ["42345678-1234-4123-a987-123456789abc", '{"deploymentState": "FAILED"}']
        with TemporaryDirectory() as directory:
            file = Path(directory) / "sdk.zip"
            file.touch()
            with self.assertRaisesRegex(RuntimeError, "FAILED"):
                central.upload(file, "example")

    def test_reject_unrelated_files_before_signing(self):
        with TemporaryDirectory() as directory:
            folder = Path(directory)
            (folder / "unrelated.pem").touch()
            with self.assertRaisesRegex(ValueError, "unexpected"):
                central.validate_tree(folder)


if __name__ == "__main__":
    unittest.main()
