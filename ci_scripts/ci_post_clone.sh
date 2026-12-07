#!/bin/sh
set -eu
[ "${CI_XCODE_CLOUD:-}" = TRUE ] || exit 0
declare_export=
if [ "${CI_BUNDLE_ID:-}" = au.net.x.hive2pad ]; then
    case "${CI_WORKFLOW:-}" in
        "Internal TestFlight Build")
            : "${HIVE_LEGACY_SERVER_ORIGIN:?Set the legacy server origin in Xcode Cloud}"
            declare_export=1 ;;
        "Public TestFlight Build")
            # External testers and App Review never get the private legacy origin.
            if [ -n "${HIVE_LEGACY_SERVER_ORIGIN:-}" ]; then
                echo "Remove HIVE_LEGACY_SERVER_ORIGIN from the public workflow" >&2
                exit 1
            fi
            declare_export=1 ;;
    esac
fi
if [ -n "$declare_export" ]; then
    /usr/libexec/PlistBuddy -c "Add :ITSAppUsesNonExemptEncryption bool false" \
        "$CI_PRIMARY_REPOSITORY_PATH/Resources/Hive2/iOS-Info.plist"
fi
python3 "$(dirname "$0")/stamp_build.py"
python3 "$(dirname "$0")/trust_package_plugin.py"
