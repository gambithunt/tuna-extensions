#!/bin/bash
# Copies the built skin into Tuna and restarts Tuna to load it. Use --no-restart to restart it yourself.
set -euo pipefail
SOURCE="$(cd "$(dirname "$0")" && pwd)/Dist/GlassSkin.framework"
TARGET="$HOME/Library/Application Support/Tuna/ExtensionsDev/GlassSkin.framework"
[[ -d "$SOURCE" ]] || { printf 'Run build.sh first.\n' >&2; exit 1; }
codesign --verify --deep --strict "$SOURCE"
mkdir -p "$(dirname "$TARGET")"
# Remove first: overwriting the file in place could crash a Tuna that has it loaded.
rm -rf "$TARGET"
ditto "$SOURCE" "$TARGET"
NEXT='choose Liquid Glass in its theme settings. This needs Tuna Pro.'
if [[ "${1:-}" == "--no-restart" ]]; then
  printf 'Installed. Quit and reopen Tuna, then %s\n' "$NEXT"
  exit 0
fi
printf 'Installed. Restarting Tuna to load the skin.\n'
osascript -e 'tell application "Tuna" to quit'
# Wait for Tuna to finish quitting; relaunching too early fails with error -600.
for _ in $(seq 1 50); do pgrep -xq Tuna || break; sleep 0.2; done
# macOS can still refuse for a moment after the process is gone, so retry.
for attempt in $(seq 1 10); do
  if open -a Tuna 2>/dev/null; then break; fi
  if [[ "$attempt" == 10 ]]; then printf 'Installed, but Tuna did not reopen. Open it yourself.\n' >&2; exit 1; fi
  sleep 1
done
printf 'When Tuna opens, %s\n' "$NEXT"
