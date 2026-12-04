#!/usr/bin/env bash
# Prove the Watch app embedded in a built Hive2Pad.app came from this build.
# Run after a signed Hive2Pad build, before installing on the phone:
#   scripts/verify-watch.sh <Hive2Pad.app> <full commit sha> <build start, epoch seconds>
# The phone installs the Watch app itself, so this is the only guard on it.
set -euo pipefail
[ $# -eq 3 ] || { echo "usage: $0 <Hive2Pad.app> <sha> <build-start-epoch>" >&2; exit 1; }
phone=$1 sha=$2 start=$3
watch=$phone/Watch/Hive2Watch.app
fail() { echo "verify-watch: $*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null || true; }
team() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }

[ -d "$watch" ] || fail "no embedded $watch"
[ "$(plist "$watch" CFBundleIdentifier)" = au.net.x.hive2pad.watchkitapp ] || fail "wrong Watch bundle id"
[ "$(plist "$watch" WKApplication)" = true ] || fail "Watch app lacks WKApplication"
[ "$(plist "$watch" WKCompanionAppBundleIdentifier)" = "$(plist "$phone" CFBundleIdentifier)" ] \
  || fail "Watch companion id does not match the phone app"

# The newest binary must be from this build and carry this commit.
# grep without -q reads all of its input, so pipefail never sees a SIGPIPE.
found=0
for bin in "$watch/Hive2Watch" "$watch/Hive2Watch.debug.dylib"; do
  [ -f "$bin" ] || continue
  [ "$(stat -f %m "$bin")" -gt "$start" ] || fail "$bin was not written by this build"
  if strings "$bin" | grep -F "hive-build-$sha" >/dev/null; then found=1; fi
done
[ "$found" = 1 ] || fail "Watch binary does not contain commit $sha"
# Current features: the outcome checks from the Oct-16 review.
for text in "Snoozed with no wake time" "Now snoozed, not settled"; do
  found=0
  for bin in "$watch/Hive2Watch" "$watch/Hive2Watch.debug.dylib"; do
    if [ -f "$bin" ] && strings "$bin" | grep -F "$text" >/dev/null; then found=1; fi
  done
  [ "$found" = 1 ] || fail "Watch binary lacks \"$text\" (old source?)"
done

[ -f "$watch/Assets.car" ] || fail "Watch app has no Assets.car (icon missing)"
codesign --verify --strict "$watch" || fail "Watch app fails codesign --verify"
codesign --verify --strict --deep "$phone" || fail "phone app fails codesign --verify --deep"
[ -n "$(team "$watch")" ] && [ "$(team "$watch")" = "$(team "$phone")" ] || fail "Watch and phone are signed by different teams"
echo "verify-watch: $watch is commit $sha, built after $start, signed by $(team "$watch")"
