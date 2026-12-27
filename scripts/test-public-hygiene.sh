#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CHECK="$SCRIPT_DIR/check-public-hygiene.sh"

# 1. Repository itself must pass cleanly.
"$CHECK" "$(cd "$SCRIPT_DIR/.." && pwd)"

# 2. Synthetic dirty directory must fail closed for each forbidden class.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for sample in \
  "host=vm130.example" \
  "relay=https://box.tail1234.ts.net" \
  "ip=100.64.12.34" \
  "agent=bumble" \
  "-----BEGIN OPENSSH PRIVATE KEY-----"; do
  rm -rf "$TMP/case"
  mkdir -p "$TMP/case"
  printf '%s\n' "$sample" > "$TMP/case/leak.txt"
  if "$CHECK" "$TMP/case" >/dev/null 2>&1; then
    echo "FAIL: hygiene check did not reject sample: $sample" >&2
    exit 1
  fi
done

echo "test-public-hygiene: ALL PASSED"
