#!/bin/sh
set -eu
[ "${CI_XCODE_CLOUD:-}" = TRUE ] || exit 0
if [ "${CI_BUNDLE_ID:-}" = au.net.x.hive2pad ] &&
   [ "${CI_WORKFLOW:-}" = "Internal TestFlight Build" ]; then
    : "${HIVE_LEGACY_SERVER_ORIGIN:?Set the legacy server origin in Xcode Cloud}"
    /usr/libexec/PlistBuddy -c "Add :ITSAppUsesNonExemptEncryption bool false" \
        "$CI_PRIMARY_REPOSITORY_PATH/Resources/Hive2/iOS-Info.plist"
fi
python3 "$(dirname "$0")/stamp_build.py"
python3 "$(dirname "$0")/trust_package_plugin.py"
