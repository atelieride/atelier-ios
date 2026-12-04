"""Tests for scripts/device-test.sh, through its --dry-run: python3 -I -m unittest discover -s scripts/tests"""
import subprocess
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "device-test.sh"
UDID = "00008150-000435383687801C"


def dry_run(*args):
    done = subprocess.run([str(SCRIPT), *args, "--dry-run"], capture_output=True, text=True, timeout=60)
    return done.returncode, done.stdout + done.stderr


class DryRun(unittest.TestCase):
    def test_the_unit_tests_by_default_on_the_iphone_named_by_its_udid(self):
        status, out = dry_run(UDID)
        self.assertEqual(status, 0, out)
        self.assertIn(f"platform=iOS,id={UDID}", out)
        self.assertIn("build-for-testing", out)
        self.assertIn("test-without-building", out)
        self.assertIn("-only-testing:AtelierCoreTests", out)
        self.assertNotIn("-only-testing:AtelierUITests", out)

    def test_ui_and_all(self):
        status, out = dry_run(UDID, "ui")
        self.assertEqual(status, 0, out)
        self.assertIn("-only-testing:AtelierUITests", out)
        self.assertNotIn("-only-testing:AtelierCoreTests", out)
        status, out = dry_run(UDID, "all")
        self.assertEqual(status, 0, out)
        self.assertNotIn("-only-testing:", out)

    def test_tests_named_run_alone(self):
        status, out = dry_run(UDID, "-only-testing:AtelierCoreTests/SharedGroupTests")
        self.assertEqual(status, 0, out)
        self.assertIn("-only-testing:AtelierCoreTests/SharedGroupTests", out)
        self.assertEqual(out.count("-only-testing:"), 1, out)

    def test_the_provisioning_flags_are_there_for_the_ui_test_runner(self):
        _, out = dry_run(UDID, "ui")
        self.assertIn("-allowProvisioningUpdates", out)

    def test_an_iphone_is_required_and_unknown_modes_are_refused(self):
        status, out = dry_run()
        self.assertNotEqual(status, 0)
        self.assertIn("Which iPhone?", out)
        status, out = dry_run(UDID, "sideways")
        self.assertNotEqual(status, 0)
        self.assertIn("sideways", out)


if __name__ == "__main__":
    unittest.main()
