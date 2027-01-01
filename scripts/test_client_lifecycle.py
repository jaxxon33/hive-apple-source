"""Source checks for iOS-only paths that cannot be triggered by the CLI tests."""
from pathlib import Path
import re
import unittest

SOURCES = Path(__file__).resolve().parents[1] / "Sources"
PUSH = (SOURCES / "App/PushNotifications.swift").read_text()
VOICE = (SOURCES / "Voice/VoiceAudio.swift").read_text()
COMPOSER = (SOURCES / "Signing/ComposerView.swift").read_text()


class ClientLifecycleTests(unittest.TestCase):
    def test_unpair_invalidates_the_previous_push_registration(self):
        sync = PUSH.split("func sync(", 1)[1].split("func didReceive", 1)[0]
        self.assertRegex(sync, r"guard store\.scope != nil else \{[^}]*uploadedKey = nil\s+return")
        self.assertLess(sync.index("uploadedKey = nil"), sync.index("uploadToken()"))

    def test_notification_completion_and_expiry_share_one_end_guard(self):
        finish = PUSH.split("let finishBackgroundTask =", 1)[1].split("\n    }", 1)[0]
        self.assertRegex(finish, r"DispatchQueue\.main\.async\s*\{\s*let task = bgTask\s+"
                         r"bgTask = \.invalid\s+if task != \.invalid\s*\{\s*"
                         r"UIApplication\.shared\.endBackgroundTask\(task\)")
        expiry, completion = finish.split("UNUserNotificationCenter.current().add(request)")
        self.assertIn("finishBackgroundTask()", expiry.split("beginBackgroundTask")[1])
        self.assertIn("finishBackgroundTask()", completion)

    def test_audio_configuration_changes_can_end_capture(self):
        observer = VOICE.split("let configObserver =", 1)[1]
        self.assertIn(".AVAudioEngineConfigurationChange", observer)
        self.assertIn("routeChanged = true", observer.split("defer")[0])
        self.assertIn("removeObserver(configObserver)", observer)
        self.assertIn("if routeChanged || finishRequested", observer)

    def test_attachment_preparation_runs_in_detached_tasks(self):
        for method, operation in [("importFiles", "prepareFile"),
                                  ("importPhotos", "preparePhoto"),
                                  ("importCapturedPhoto", "preparePhoto")]:
            with self.subTest(method=method):
                body = COMPOSER.split("func " + method + "(", 1)[1].split("\n    }", 1)[0]
                tasks = re.findall(r"Task\.detached\([^)]*\)\s*\{(.*?)\}\s*\.value", body, re.S)
                self.assertEqual(len(tasks), 1)
                self.assertIn("AttachmentUpload." + operation + "(", tasks[0])


if __name__ == "__main__":
    unittest.main()
