#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="${TUNATOOLS_BUILD_DIR:-$ROOT/../.build/TunaTools}"
mkdir -p "$BUILD"
PORT_FILE="$BUILD/fixture-port"
python3 -m http.server 0 --bind 127.0.0.1 >"$BUILD/fixture.log" 2>&1 &
PID=$!
cleanup() { kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true; }
trap cleanup EXIT
for _ in {1..30}; do
  PORT="$(lsof -Pan -p "$PID" -iTCP -sTCP:LISTEN -Fn 2>/dev/null | awk -F: '/^n127\.0\.0\.1:/{print $2; exit}')" || PORT=""
  if [[ -n "${PORT:-}" ]]; then break; fi
  sleep 0.1
done
[[ -n "${PORT:-}" ]] || { printf 'Fixture did not expose a listening port.\n' >&2; exit 1; }
printf '%s\n' "$PORT" > "$PORT_FILE"
curl --fail --silent "http://127.0.0.1:$PORT/" >/dev/null
kill "$PID"
wait "$PID" 2>/dev/null || true
if lsof -Pan -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | grep -q .; then
  printf 'Fixture port %s remained listening after stop.\n' "$PORT" >&2
  exit 1
fi
trap - EXIT
printf 'Passed controlled fixture discovery and stop on TCP port %s.\n' "$PORT"
