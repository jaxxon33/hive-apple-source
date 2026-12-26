#!/bin/sh
set -eu
[ "${CI_XCODE_CLOUD:-}" = TRUE ] || exit 0
if [ "${CI_BUNDLE_ID:-}" = au.net.x.hive2pad ]; then
    case "${CI_WORKFLOW:-}" in
        "Internal TestFlight Build")
            : "${HIVE_LEGACY_SERVER_ORIGIN:?Set the legacy server origin in Xcode Cloud}" ;;
        *)
            # External testers and App Store Review never get a private legacy origin.
            if [ -n "${HIVE_LEGACY_SERVER_ORIGIN:-}" ]; then
                echo "Remove HIVE_LEGACY_SERVER_ORIGIN from non-internal workflows" >&2
                exit 1
            fi ;;
    esac
    plist="$CI_PRIMARY_REPOSITORY_PATH/Resources/Hive2/iOS-Info.plist"
    python3 - "$plist" <<'PLIST'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    if plistlib.load(source).get("ITSAppUsesNonExemptEncryption") is not False:
        sys.exit("Expected ITSAppUsesNonExemptEncryption to be false in the checked-in iOS plist")
PLIST
fi
python3 "$(dirname "$0")/stamp_build.py"
python3 "$(dirname "$0")/trust_package_plugin.py"
