#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CHECK="$SCRIPT_DIR/check-public-hygiene.sh"

# 1. Repository itself must pass cleanly.
"$CHECK" "$(cd "$SCRIPT_DIR/.." && pwd)"

# 2. Synthetic dirty directories must fail closed for each forbidden class
#    and print only offending paths (never the matched secret payload).
TMP="$(mktemp -d)"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null || true; rm -rf "$TMP"' EXIT

for sample in \
  "relay=https://box.tail1234.ts.net" \
  "ip=100.64.12.34" \
  "-----BEGIN OPENSSH PRIVATE KEY-----"; do
  rm -rf "$TMP/case"
  mkdir -p "$TMP/case"
  printf '%s\n' "$sample" > "$TMP/case/leak.txt"
  set +e
  OUT=$("$CHECK" "$TMP/case" 2>&1)
  RC=$?
  set -e
  if [ "$RC" -ne 1 ]; then
    echo "FAIL: hygiene check exited $RC (expected 1) for sample" >&2
    exit 1
  fi
  case "$OUT" in
    *"leak.txt"*) ;;
    *)
      echo "FAIL: hygiene check did not report offending file path" >&2
      exit 1
      ;;
  esac
  case "$OUT" in
    *"$sample"*)
      echo "FAIL: hygiene check echoed matched secret content instead of paths only" >&2
      exit 1
      ;;
  esac
done

# 3. Caller-supplied extra private patterns file works without embedding names in public source.
rm -rf "$TMP/extra-case"
mkdir -p "$TMP/extra-case"
printf '# comment\nSYNTHETIC_PRIVATE_MARKER_42\n' > "$TMP/extra.patterns"
printf 'token=SYNTHETIC_PRIVATE_MARKER_42\n' > "$TMP/extra-case/custom.txt"
set +e
OUT=$(HYGIENE_EXTRA_PATTERNS_FILE="$TMP/extra.patterns" "$CHECK" "$TMP/extra-case" 2>&1)
RC=$?
set -e
if [ "$RC" -ne 1 ]; then
  echo "FAIL: extra patterns file did not reject matching sample (exit $RC)" >&2
  exit 1
fi
case "$OUT" in
  *"SYNTHETIC_PRIVATE_MARKER_42"*)
    echo "FAIL: extra pattern match leaked line content" >&2
    exit 1
    ;;
esac

# 4. Scanner errors (exit >= 2) must fail closed, never report clean.
# 4a. Non-existent target directory.
if "$CHECK" "$TMP/does-not-exist" >/dev/null 2>&1; then
  echo "FAIL: missing directory reported clean" >&2
  exit 1
fi

# 4b. Unreadable extra patterns file.
if HYGIENE_EXTRA_PATTERNS_FILE="$TMP/missing.patterns" "$CHECK" "$TMP/extra-case" >/dev/null 2>&1; then
  echo "FAIL: missing extra patterns file reported clean" >&2
  exit 1
fi

# 4c. Forced scanner exit 2 (invalid regex alongside a private pattern) must fail
#     closed AND suppress raw git-grep/grep diagnostics on both stdout and stderr.
printf 'SYNTHETIC_PRIVATE_MARKER_99\n[invalid-regex\n' > "$TMP/bad.patterns"

# Non-git directory (exercises grep)
rm -rf "$TMP/clean-case"
mkdir -p "$TMP/clean-case"
printf 'hello world\n' > "$TMP/clean-case/ok.txt"
set +e
HYGIENE_EXTRA_PATTERNS_FILE="$TMP/bad.patterns" "$CHECK" "$TMP/clean-case" >"$TMP/grep.out" 2>"$TMP/grep.err"
RC=$?
set -e
if [ "$RC" -lt 2 ]; then
  echo "FAIL: grep scanner error exited $RC instead of failing closed (>= 2)" >&2
  exit 1
fi
for stream in "$TMP/grep.out" "$TMP/grep.err"; do
  if grep -Fq "SYNTHETIC_PRIVATE_MARKER_99" "$stream" || grep -Fq "[invalid-regex" "$stream"; then
    echo "FAIL: grep scanner error leaked private pattern to $stream" >&2
    exit 1
  fi
done

# Git worktree (exercises git grep)
rm -rf "$TMP/git-case"
mkdir -p "$TMP/git-case"
git -C "$TMP/git-case" init -q
git -C "$TMP/git-case" config user.email "test@example.com"
git -C "$TMP/git-case" config user.name "Test"
printf 'hello world\n' > "$TMP/git-case/ok.txt"
git -C "$TMP/git-case" add ok.txt
git -C "$TMP/git-case" commit -q -m "init"
set +e
HYGIENE_EXTRA_PATTERNS_FILE="$TMP/bad.patterns" "$CHECK" "$TMP/git-case" >"$TMP/gitgrep.out" 2>"$TMP/gitgrep.err"
RC=$?
set -e
if [ "$RC" -lt 2 ]; then
  echo "FAIL: git grep scanner error exited $RC instead of failing closed (>= 2)" >&2
  exit 1
fi
for stream in "$TMP/gitgrep.out" "$TMP/gitgrep.err"; do
  if grep -Fq "SYNTHETIC_PRIVATE_MARKER_99" "$stream" || grep -Fq "[invalid-regex" "$stream"; then
    echo "FAIL: git grep scanner error leaked private pattern to $stream" >&2
    exit 1
  fi
done

echo "test-public-hygiene: ALL PASSED"
