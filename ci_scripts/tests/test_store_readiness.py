import json
import os
from pathlib import Path
import plistlib
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]


class StoreReadinessTests(unittest.TestCase):
    def test_privacy_manifest_declares_no_collection_and_user_defaults(self):
        manifest = plistlib.loads((ROOT / "Resources/PrivacyInfo.xcprivacy").read_bytes())
        self.assertIs(manifest["NSPrivacyTracking"], False)
        self.assertEqual(manifest["NSPrivacyTrackingDomains"], [])
        self.assertEqual(manifest["NSPrivacyCollectedDataTypes"], [])
        api_types = {
            item["NSPrivacyAccessedAPIType"]: item["NSPrivacyAccessedAPITypeReasons"]
            for item in manifest["NSPrivacyAccessedAPITypes"]
        }
        self.assertEqual(
            api_types,
            {"NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"]},
        )

    def test_ios_info_plist_versions_export_and_orientations(self):
        plist = plistlib.loads((ROOT / "Resources/Hive2/iOS-Info.plist").read_bytes())
        self.assertEqual(plist["CFBundleShortVersionString"], "$(MARKETING_VERSION)")
        self.assertEqual(plist["CFBundleVersion"], "$(CURRENT_PROJECT_VERSION)")
        self.assertIs(plist["ITSAppUsesNonExemptEncryption"], False)
        self.assertEqual(
            set(plist["UISupportedInterfaceOrientations~ipad"]),
            {
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight",
            },
        )

    def test_customer_setup_guide(self):
        guide = (ROOT / "Sources/Signing/SelfHostingGuide.swift").read_text().lower()
        for phrase in ("for testing", "this preview", "app store readiness", "before a public release", "beta"):
            self.assertNotIn(phrase, guide)
        self.assertNotIn("Xcode pairing", (ROOT / "Sources/Views/SettingsView.swift").read_text())

    def test_extensions_display_name_and_versions(self):
        for rel in (
            "ShareExtension/Pad/Info.plist",
            "ShareExtension/Mac/Info.plist",
            "Widget/Pad/Info.plist",
        ):
            plist = plistlib.loads((ROOT / rel).read_bytes())
            self.assertEqual(plist["CFBundleDisplayName"], "Hive", rel)
            self.assertEqual(plist["CFBundleShortVersionString"], "$(MARKETING_VERSION)", rel)
            self.assertEqual(plist["CFBundleVersion"], "$(CURRENT_PROJECT_VERSION)", rel)

    def test_workflow_template_is_app_store_eligible(self):
        template = json.loads((ROOT / "ci_scripts/workflow-request.template.json").read_text())
        actions = template["data"]["attributes"]["actions"]
        self.assertTrue(actions)
        for action in actions:
            self.assertEqual(action["buildDistributionAudience"], "APP_STORE_ELIGIBLE")

    def test_privacy_policy_has_support_email(self):
        privacy = (ROOT / "PRIVACY.md").read_text()
        self.assertIn("paul@x.net.au", privacy)

    def test_post_clone_rejects_legacy_origin_on_non_internal_workflows(self):
        script = ROOT / "ci_scripts/ci_post_clone.sh"
        for workflow in ("Public TestFlight Build", "Public TestFlight and App Store", "App Store Release"):
            env = {
                "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                "CI_XCODE_CLOUD": "TRUE",
                "CI_BUNDLE_ID": "au.net.x.hive2pad",
                "CI_WORKFLOW": workflow,
                "HIVE_LEGACY_SERVER_ORIGIN": "https://example.invalid:3193",
                "CI_PRIMARY_REPOSITORY_PATH": str(ROOT),
                "CI_COMMIT": "a" * 40,
            }
            res = subprocess.run(["sh", str(script)], env=env, capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0, workflow)
            self.assertIn("HIVE_LEGACY_SERVER_ORIGIN", res.stderr, workflow)


if __name__ == "__main__":
    unittest.main()
