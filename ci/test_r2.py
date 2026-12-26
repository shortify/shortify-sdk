"""Test the Shortify registry without a Cloudflare account or a signing key."""
import os
import unittest
import xml.etree.ElementTree as ET
from subprocess import CompletedProcess
from unittest.mock import patch

import r2
import release
from version import VERSION


class R2Test(unittest.TestCase):
    def test_only_maven_suite(self):
        self.assertEqual(release.matrix("r2"), {"include": [{"suite": "maven", "os": "xcode-27"}]})
        with patch.dict(os.environ, GITHUB_REPOSITORY=release.REPOSITORY,
                        GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REF="refs/heads/main"):
            with self.assertRaises(ValueError):
                release.check_context("r2", VERSION)

    @patch("release.run")
    def test_backfill_cannot_ship_changed_code(self, run):
        with patch.dict(os.environ, GITHUB_REPOSITORY=release.REPOSITORY, GITHUB_SHA="tools",
                        GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REF="refs/tags/v-maven." + VERSION):
            with self.assertRaises(ValueError):
                release.check_context("maven", VERSION)
            run.side_effect = ["tools", "sdk", "tools", "", "java/build.gradle.kts"]
            with self.assertRaisesRegex(ValueError, "inputs differ"):
                release.check_context("r2", VERSION)
            run.side_effect = ["tools", "sdk", "tools", "", "", "sdk", "sdk",
                               '{"tag_name":"v' + VERSION + '","draft":false,"prerelease":false}']
            self.assertEqual(release.check_context("r2", VERSION), "tools")

    def test_index_preserves_releases(self):
        prior = None
        for version in ("0.1.10", "0.1.2", "0.1.10"):
            with patch.object(r2, "VERSION", version):
                prior = r2.index("shortify", prior)
        root = ET.fromstring(prior)
        self.assertEqual(root.findtext("versioning/latest"), "0.1.10")
        self.assertEqual([v.text for v in root.findall("versioning/versions/version")], ["0.1.2", "0.1.10"])
        with self.assertRaises(ValueError):
            r2.index("shortify-java", prior)

    @patch("r2.s3", return_value=CompletedProcess([], 1, "", "(PreconditionFailed)"))
    @patch("r2.existing", return_value=b"original")
    def test_no_replacement(self, existing, s3):
        r2.put("example.jar", b"original")
        self.assertEqual(s3.call_args.args[-2:], ("--if-none-match", "*"))
        with self.assertRaisesRegex(ValueError, "Refusing"):
            r2.put("example.jar", b"changed")
        with patch("r2.verify_signature", side_effect=ValueError("untrusted")):
            with self.assertRaisesRegex(ValueError, "untrusted"):
                r2.put("example.jar.asc", b"new signature")

    @patch("r2.s3", return_value=CompletedProcess([], 1, "", "(AccessDenied)"))
    def test_read_error_cannot_reset_metadata(self, s3):
        with self.assertRaisesRegex(RuntimeError, "Cannot read"):
            r2.update_index("shortify")
        self.assertEqual(s3.call_count, 1)

    def test_checksums(self):
        self.assertEqual(r2.checksums("test", b"abc")["test.sha256"],
                         b"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")


if __name__ == "__main__":
    unittest.main()
