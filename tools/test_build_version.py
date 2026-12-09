import unittest
from types import SimpleNamespace
from unittest.mock import patch

from build_version import CI_EPOCH, resolve, verify_apk

STAMP = CI_EPOCH + 66010


class BuildVersionTest(unittest.TestCase):
    def test_reruns_keep_version_core_and_change_artifact_identity(self):
        first = resolve("0.1.18-bluetooth.1+18", "refs/heads/main", 1234, 1, STAMP)
        rerun = resolve("0.1.18-bluetooth.1+18", "refs/heads/main", 1234, 2, STAMP)
        self.assertEqual(first["name"], rerun["name"])
        self.assertEqual(first["label"], "0.1.18+7601.gh.1234.1")
        self.assertEqual(rerun["label"], "0.1.18+7601.gh.1234.2")

    def test_stable_tag_must_match_source(self):
        self.assertEqual(resolve("0.1.18+18", "refs/tags/v0.1.18", 1234, 1, STAMP)["name"], "0.1.18")
        with self.assertRaisesRegex(ValueError, "Stable tag must be"):
            resolve("0.1.18+18", "refs/tags/v0.1.19", 1234, 1, STAMP)

    def test_invalid_versions_and_attempts_fail(self):
        with self.assertRaisesRegex(ValueError, "Invalid application version"):
            resolve("0.01.18", "refs/heads/main", 1234, 1, STAMP)
        with self.assertRaisesRegex(ValueError, "attempt"):
            resolve("0.1.18+18", "refs/heads/main", 1234, 0, STAMP)

    def test_apk_verification_rejects_metadata_mismatch(self):
        args = SimpleNamespace(aapt="aapt", apk="revline.apk", name="0.1.18", number="7601")
        with patch("build_version.subprocess.check_output") as read_package:
            read_package.return_value = "package: name='com.revline.revline' versionCode='7601' versionName='0.1.18'"
            verify_apk(args)
            read_package.return_value = read_package.return_value.replace("7601", "7600")
            with self.assertRaisesRegex(ValueError, "Expected APK version"):
                verify_apk(args)

    def test_later_build_upgrades_across_workflows(self):
        first = resolve("0.1.18+18", "refs/heads/main", 1234, 1, STAMP)
        parallel = resolve("0.1.18+18", "refs/heads/main", 1235, 1, STAMP)
        later = resolve("0.1.18+18", "refs/heads/main", 1236, 1, STAMP + 10)
        self.assertNotEqual(first["label"], parallel["label"])
        self.assertEqual(later["number"], first["number"] + 1)
        self.assertEqual(later["macos_number"], "1.76.2")


if __name__ == "__main__":
    unittest.main()
