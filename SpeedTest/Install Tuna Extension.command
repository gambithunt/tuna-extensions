#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$ROOT/Dist/SpeedTestExtension.framework"
TARGET="$HOME/Library/Application Support/Tuna/ExtensionsDev/SpeedTestExtension.framework"
if [[ ! -d "$SOURCE" ]]; then printf 'Build the extension first using build.sh.\n'; exit 1; fi
codesign --verify --deep --strict "$SOURCE"
mkdir -p "$(dirname "$TARGET")"
# Keep only the most recent backup of the previous install.
if [[ -e "$TARGET" ]]; then
  for old in "$TARGET".backup-*; do [[ -e "$old" ]] && rm -rf "$old"; done
  mv "$TARGET" "$TARGET.backup-$(date +%Y%m%d-%H%M%S)"
fi
ditto "$SOURCE" "$TARGET"
if [[ "${1:-}" == "--no-restart" ]]; then
  printf '\nInstalled speedtest. Restart Tuna to load the extension.\n'
  exit 0
fi
printf '\nInstalled speedtest. Restarting Tuna to load the extension.\n'
osascript -e 'tell application "Tuna" to quit'
# Wait for Tuna to finish quitting; relaunching too early fails with error -600.
for _ in $(seq 1 50); do pgrep -xq Tuna || break; sleep 0.2; done
# macOS can still refuse for a moment after the process is gone, so retry.
for attempt in $(seq 1 10); do
  if open -a Tuna 2>/dev/null; then break; fi
  if [[ "$attempt" == 10 ]]; then printf 'Installed, but Tuna did not reopen. Open it yourself.\n' >&2; exit 1; fi
  sleep 1
done
printf '\nIf Tuna asks, review and trust this local extension. Then type speedtest and press Enter.\n'
