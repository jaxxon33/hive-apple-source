import importlib.util
from pathlib import Path
import tempfile
import unittest

spec=importlib.util.spec_from_file_location("stamp_build",Path(__file__).parents[1]/"stamp_build.py")
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class StampTests(unittest.TestCase):
    def test_exact_commit_and_missing_placeholder(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"Sources/App/BuildInfo.swift"
            p.parent.mkdir(parents=True)
            p.write_text('let stamp = "hive-build-dev"')
            module.stamp(d,"a"*40)
            self.assertIn("hive-build-"+"a"*40,p.read_text())
            with self.assertRaises(ValueError):module.stamp(d,"b"*40)
    def test_invalid_commit_does_not_change_source(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"Sources/App/BuildInfo.swift"
            p.parent.mkdir(parents=True)
            p.write_text('let stamp = "hive-build-dev"')
            with self.assertRaises(ValueError):module.stamp(d,"bad; command")
            self.assertIn("hive-build-dev",p.read_text())

    def test_legacy_origin_is_added_only_for_an_explicit_https_origin(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            stamp = root / "Sources/App/BuildInfo.swift"
            address = root / "Sources/Services/ServerAddress.swift"
            stamp.parent.mkdir(parents=True)
            address.parent.mkdir(parents=True)
            stamp.write_text('let stamp = "hive-build-dev"')
            address.write_text('let legacyServerOrigin = ""')
            for invalid in ("http://hive.example", "https://hive.example/path",
                            "https://user@hive.example", "https://hive.example:99999"):
                with self.assertRaises(ValueError):
                    module.stamp(root, "a" * 40, invalid)
                self.assertIn("hive-build-dev", stamp.read_text())
                self.assertEqual(address.read_text(), 'let legacyServerOrigin = ""')
            module.stamp(root, "a" * 40, "https://hive.example:3193")
            self.assertIn("hive-build-" + "a" * 40, stamp.read_text())
            self.assertEqual(address.read_text(), 'let legacyServerOrigin = "https://hive.example:3193"')
