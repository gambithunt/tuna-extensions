# TunaTools

TunaTools adds two native Tuna commands: **ports** discovers listening ports and
**connection** presents connection diagnostics. Both open focused native windows;
press **Escape** to dismiss and reopen them from Tuna. The extension uses no
elevated permissions. Connection and port inspection use local system/network
facilities as described by each window; network failures are shown as failures,
not fabricated results. Connection uses the HTTPS provider `api.ipify.org` for
public IP, the system route's gateway and `1.1.1.1` for bounded ping checks, plus
system DNS resolution of `example.com`. The public-IP request is limited to 5
seconds, DNS to 3 seconds, route lookup to 2 seconds, and each ping check uses at
most 3 packets with a 5-second bound.

Requires macOS 26, Tuna 0.118+, and TunaKit 1.25+. It does not install a helper,
modify firewall settings, or require administrator access.

**connection** is keyboard-first: **1** copies Public IP, **2** Local IP,
**3** Gateway, and **4** Interface; **↑**/**↓** select a check row and **Return**
(or keypad Enter) copies it; **⌘C** copies the full report and **R** or **⌘R**
refreshes. Every summary card and check row also has a copy button; a centered
Liquid Glass confirmation popup reports each copy or unavailable value.
**Escape** closes the window.

**ports** can stop only verified, user-owned development processes: common
interpreters (including framework-hosted Python from Xcode, python.org, and
Homebrew), and binaries under your home directory, `/usr/local/bin`, or
`/opt/homebrew/bin`. GUI applications and processes under `/System`, `/usr/libexec`,
`/bin`, or `/sbin` remain protected.

## Build, test, install

From this directory:

```sh
./build.sh                       # bundle-load test plus worker feature scripts
./test-ports.sh                   # parser + controlled-process worker test
./test-connection.sh              # bounded diagnostics worker test
./test-window.sh                  # GUI integration: both windows, Escape, reopen
./installer --no-restart          # verify, backup, install; do not restart Tuna
./installer                      # install and restart Tuna
```

From the repo root, `scripts/fetch-tunakit.sh` populates the SDK (or set
`TUNAKIT_ZIP` to a local zip). `build.sh` uses
`../sdk/TunaKit.xcframework/macos-arm64_x86_64` and the repo-wide
`../.build/TunaTools` cache (override with `TUNAKIT_FRAMEWORK_DIR` and
`TUNATOOLS_BUILD_DIR`). If the SDK is missing, `build.sh` runs
`../scripts/fetch-tunakit.sh` automatically. It signs the local framework,
loads it through TunaKit before scanning, checks the static catalog, and runs
both worker feature test scripts (not merely typechecking them). It also runs a
controlled local HTTP fixture that discovers and stops an actual listening TCP
port, including a framework-hosted Python server. `Dist/TunaTools Preview.app` supports
`--ports` and `--connection` for window-only checks.

The installer backs up an existing framework outside `ExtensionsDev` under
`~/Library/Application Support/Tuna/ExtensionsBackups`, verifies signatures
before and after copying, and installs only `TunaToolsExtension.framework`.

To uninstall, quit Tuna and remove the installed framework:

```sh
rm -rf "$HOME/Library/Application Support/Tuna/ExtensionsDev/TunaToolsExtension.framework"
```

Then reopen Tuna. Existing backups are retained separately.
