#!/usr/bin/env bash
# Fails if any tracked text file in this public repository contains forbidden
# Tailscale hostnames/addresses, private key headers, or caller-supplied extra
# private patterns (via HYGIENE_EXTRA_PATTERNS_FILE).
# Prints offending file paths only (never matching line contents) and fails closed
# on scanner errors (exit >= 2).
# Keeps App Store / Xcode Cloud identifiers (bundle IDs, App Groups, team ID) intact.
set -euo pipefail

if [ $# -ge 1 ]; then
  ROOT="$1"
else
  ROOT="$(git rev-parse --show-toplevel)"
fi

if [ ! -d "$ROOT" ]; then
  echo "Public-repo hygiene check ERROR — target directory does not exist: $ROOT" >&2
  exit 2
fi

cd "$ROOT"

# Generic private infrastructure / secret classes only — never embed personal names
# or private hostnames in public source.
PATTERN='(\.ts\.net\b|\b100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.[0-9]+\.[0-9]+\b|-----BEGIN (RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----)'

if [ -n "${HYGIENE_EXTRA_PATTERNS_FILE:-}" ]; then
  if [ ! -r "$HYGIENE_EXTRA_PATTERNS_FILE" ]; then
    echo "Public-repo hygiene check ERROR — unreadable HYGIENE_EXTRA_PATTERNS_FILE" >&2
    exit 2
  fi
  EXTRA_PATTERNS=""
  while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    case "$line" in
      \#*) continue ;;
    esac
    if [ -n "$EXTRA_PATTERNS" ]; then
      EXTRA_PATTERNS="${EXTRA_PATTERNS}|${line}"
    else
      EXTRA_PATTERNS="${line}"
    fi
  done < "$HYGIENE_EXTRA_PATTERNS_FILE"
  if [ -n "$EXTRA_PATTERNS" ]; then
    PATTERN="(${PATTERN}|${EXTRA_PATTERNS})"
  fi
fi

set +e
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  MATCHES=$(git grep -lIE "$PATTERN" -- . \
    ':!scripts/check-public-hygiene.sh' \
    ':!scripts/test-public-hygiene.sh' \
    ':!*.mp4' ':!*.png' ':!*.jpg' ':!*.jpeg' ':!*.webp' ':!*.icns' 2>/dev/null)
  STATUS=$?
else
  MATCHES=$(grep -rlIE "$PATTERN" . \
    --exclude='check-public-hygiene.sh' \
    --exclude='test-public-hygiene.sh' \
    --exclude='*.mp4' --exclude='*.png' --exclude='*.jpg' \
    --exclude='*.jpeg' --exclude='*.webp' --exclude='*.icns' 2>/dev/null)
  STATUS=$?
fi
set -e

if [ "$STATUS" -eq 0 ]; then
  echo "Public-repo hygiene check FAILED — forbidden references found in:" >&2
  printf '%s\n' "$MATCHES" >&2
  exit 1
elif [ "$STATUS" -ne 1 ]; then
  echo "Public-repo hygiene check ERROR — scanner failed with exit code $STATUS" >&2
  exit 2
fi

echo "Public-repo hygiene check passed: $ROOT"
