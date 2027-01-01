#!/usr/bin/env bash
# Starts the local test servers that the Hive2Pad and Hive2TV UI tests connect to.
# Leave it running while the tests run. Press Ctrl-C to stop every server.
set -euo pipefail
cd "$(dirname "$0")/.."

pids=()
stop() { [ ${#pids[@]} -eq 0 ] || kill "${pids[@]}" 2>/dev/null || true; }
trap stop EXIT
trap 'exit 0' INT TERM

serve() {
  local port=$1
  shift
  env HIVE_FIXTURE_PORT="$port" "$@" python3 Tests/serve-fixture.py 2>/dev/null &
  pids+=("$!")
}

serve 18762
serve 18763 HIVE_FIXTURE_NO_TELEMETRY=1
serve 18764 HIVE_FIXTURE_SETTLE=1
serve 18765 HIVE_FIXTURE_IMAGES=1
serve 18766 HIVE_FIXTURE_RECENT=1
serve 18767 HIVE_FIXTURE_WORKING=1
serve 18768 HIVE_FIXTURE_CHAT=1
serve 18769 HIVE_FIXTURE_DESKTOP=1
serve 18770 HIVE_FIXTURE_TOOLS=1
serve 18771 HIVE_FIXTURE_TOOLS=1 HIVE_FIXTURE_PAIRING_PENDING=1
serve 18772 HIVE_FIXTURE_ROUTINE=1
serve 18773 HIVE_FIXTURE_ROUTINE=1 HIVE_FIXTURE_ROUTINE_PLAIN=1
serve 18774 HIVE_FIXTURE_DISPLAYS=1

sleep 1
for pid in "${pids[@]}"; do
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "A test server could not start. Check that ports 18762 to 18774 are free." >&2
    exit 1
  fi
done
echo "Test servers are running on ports 18762 to 18774. Press Ctrl-C to stop them."
wait
