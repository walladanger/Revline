import unittest
from types import SimpleNamespace
from unittest.mock import patch

from build_version import resolve, verify_apk


class BuildVersionTest(unittest.TestCase):
    def test_run_attempt_changes_identity_and_build_number(self):
        first = resolve("0.1.18-bluetooth.1+18", "refs/heads/main", 1234, 33, 1, 0)
        rerun = resolve("0.1.18-bluetooth.1+18", "refs/heads/main", 1234, 33, 2, 0)
        self.assertEqual(first["name"], rerun["name"])
        self.assertEqual(first["label"], "0.1.18+7601.gh.1234.1")
        self.assertEqual(rerun["number"], first["number"] + 1)
        self.assertNotEqual(first["windows_number"], rerun["windows_number"])

    def test_stable_tag_must_match_source(self):
        self.assertEqual(resolve("0.1.18+18", "refs/tags/v0.1.18", 1234, 33, 1, 0)["name"], "0.1.18")
        with self.assertRaisesRegex(ValueError, "Stable tag must be"):
            resolve("0.1.18+18", "refs/tags/v0.1.19", 1234, 33, 1, 0)

    def test_invalid_versions_and_attempts_fail(self):
        with self.assertRaisesRegex(ValueError, "Invalid application version"):
            resolve("0.01.18", "refs/heads/main", 1234, 33, 1, 0)
        with self.assertRaisesRegex(ValueError, "attempt"):
            resolve("0.1.18+18", "refs/heads/main", 1234, 33, 100, 0)

    def test_apk_verification_rejects_metadata_mismatch(self):
        args = SimpleNamespace(aapt="aapt", apk="revline.apk", name="0.1.18", number="7601")
        with patch("build_version.subprocess.check_output") as read_package:
            read_package.return_value = "package: name='com.revline.revline' versionCode='7601' versionName='0.1.18'"
            verify_apk(args)
            read_package.return_value = read_package.return_value.replace("7601", "7600")
            with self.assertRaisesRegex(ValueError, "Expected APK version"):
                verify_apk(args)

    def test_sequences_differ_across_workflows(self):
        builds = resolve("0.1.18+18", "refs/heads/main", 1234, 33, 1, 0)
        create_apk = resolve("0.1.18+18", "refs/heads/main", 1235, 33, 1, 1)
        self.assertNotEqual(builds["number"], create_apk["number"])
        self.assertNotEqual(builds["label"], create_apk["label"])


if __name__ == "__main__":
    unittest.main()
