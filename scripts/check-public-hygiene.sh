#!/usr/bin/env bash
# Fails if any tracked text file in this public repository contains forbidden
# personal hostnames, private agent names, Tailscale addresses, or private keys.
# Keeps App Store / Xcode Cloud identifiers (bundle IDs, App Groups, team ID) intact.
set -euo pipefail

ROOT="${1:-$(git rev-parse --show-toplevel)}"
cd "$ROOT"

PATTERN='(vm130|\bbumble\b|\bhoney\b|\.ts\.net\b|\b100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.[0-9]+\.[0-9]+\b|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----)'

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  MATCHES=$(git grep -nIE "$PATTERN" -- . \
    ':!scripts/check-public-hygiene.sh' \
    ':!scripts/test-public-hygiene.sh' \
    ':!*.mp4' ':!*.png' ':!*.jpg' ':!*.jpeg' ':!*.webp' ':!*.icns' || true)
else
  MATCHES=$(grep -rnIE "$PATTERN" . \
    --exclude='check-public-hygiene.sh' \
    --exclude='test-public-hygiene.sh' \
    --exclude='*.mp4' --exclude='*.png' --exclude='*.jpg' || true)
fi

if [ -n "$MATCHES" ]; then
  echo "Public-repo hygiene check FAILED — forbidden personal/private references found:" >&2
  echo "$MATCHES" >&2
  exit 1
fi

echo "Public-repo hygiene check passed: $ROOT"
