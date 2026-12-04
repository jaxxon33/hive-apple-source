"""Approve only the reviewed Swift package build plugin on the Cloud worker."""

import json
import os
from pathlib import Path
from tempfile import NamedTemporaryFile


PACKAGE = "swift-secp256k1"
LOCATION = "https://github.com/21-DOT-DEV/swift-secp256k1"
REVISION = "e70a10e036a55fffea31568f0af92d69b6d449cd"
TARGET = "SharedSourcesPlugin"


def approve_plugin(repository, security_directory):
    lockfile = repository / "Hive2.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    pins = json.loads(lockfile.read_text())["pins"]
    package_pins = [pin for pin in pins if pin["identity"] == PACKAGE]
    if len(package_pins) != 1:
        raise ValueError("Expected exactly one signing package pin")

    pin = package_pins[0]
    if pin["location"] != LOCATION or pin["state"]["revision"] != REVISION:
        raise ValueError("The signing package pin needs plugin review")

    approval = {"packageIdentity": PACKAGE, "targetName": TARGET, "fingerprint": REVISION}
    security_directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    approvals_file = security_directory / "plugins.json"
    try:
        approvals = json.loads(approvals_file.read_text())
    except FileNotFoundError:
        approvals = []

    if not isinstance(approvals, list):
        raise ValueError("Invalid SwiftPM plugin approvals")
    if approval in approvals:
        return

    approvals.append(approval)
    with NamedTemporaryFile(mode="w", dir=security_directory, delete=False) as output:
        temporary = Path(output.name)
        try:
            json.dump(approvals, output, indent=2)
            output.write("\n")
            output.flush()
            temporary.replace(approvals_file)
        finally:
            temporary.unlink(missing_ok=True)


if __name__ == "__main__":
    approve_plugin(
        Path(os.environ["CI_PRIMARY_REPOSITORY_PATH"]),
        Path.home() / "Library/org.swift.swiftpm/security",
    )
