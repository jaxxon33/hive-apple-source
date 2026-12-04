#!/usr/bin/env python3
"""Stamp the Cloud commit without regenerating the checked-in Xcode project."""
import json
import os
from pathlib import Path
import re
from urllib.parse import urlsplit

def stamp(root, sha, legacy_origin=""):
    if not re.fullmatch(r"[0-9a-fA-F]{40}", sha):
        raise ValueError("invalid_commit")
    path = Path(root) / "Sources/App/BuildInfo.swift"
    source = path.read_text()
    marker = '"hive-build-dev"'
    if source.count(marker) != 1:
        raise ValueError("missing_build_placeholder")
    if legacy_origin:
        if not re.fullmatch(r"https://[A-Za-z0-9.-]+(?::[0-9]{1,5})?/?", legacy_origin):
            raise ValueError("invalid_legacy_origin")
        if urlsplit(legacy_origin).port == 0:
            raise ValueError("invalid_legacy_origin")
        address_path = Path(root) / "Sources/Services/ServerAddress.swift"
        address_source = address_path.read_text()
        origin_marker = 'let legacyServerOrigin = ""'
        if address_source.count(origin_marker) != 1:
            raise ValueError("missing_legacy_origin_placeholder")
        address_path.write_text(
            address_source.replace(origin_marker, "let legacyServerOrigin = " + json.dumps(legacy_origin))
        )
    path.write_text(source.replace(marker, '"hive-build-' + sha.lower() + '"'))

if __name__ == "__main__":
    try:
        stamp(
            os.environ["CI_PRIMARY_REPOSITORY_PATH"],
            os.environ["CI_COMMIT"],
            os.environ.get("HIVE_LEGACY_SERVER_ORIGIN", ""),
        )
    except Exception:
        raise SystemExit("Cloud build stamp could not be prepared")
    print("Cloud source commit stamped")
