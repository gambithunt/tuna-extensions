# Tuna extensions

Personal extensions for [Tuna](https://github.com/tunaformac/Tuna), a macOS launcher.

## Extensions

| Extension | Folder | Tuna commands | What it does |
| --- | --- | --- | --- |
| TunaTools | `TunaTools/` | `ports`, `connection` | **ports** lists TCP listening sockets and lets you open, copy, or stop a verified development process. **connection** shows a live snapshot of active interfaces, public IP, default route/gateway, DNS, and bounded gateway/internet ping checks. |
| SpeedTest | `SpeedTest/` | `speedtest` | Native Liquid Glass speed test window. Uses Apple's `networkQuality` engine by default, with optional Ookla CLI support; **Tab** switches engine and restarts a running test, and **Escape** closes the window. |

Each extension has its own README with details on behavior, permissions, and
testing.

## Requirements

- macOS 26 or later
- Tuna 0.118 or later
- TunaKit 1.25 or later (pinned and fetched by `scripts/fetch-tunakit.sh`)

## New Mac setup

```sh
git clone https://github.com/gambithunt/tuna-extensions.git ~/Documents/code/tuna-extensions
cd ~/Documents/code/tuna-extensions
scripts/fetch-tunakit.sh
```

`scripts/fetch-tunakit.sh` downloads the pinned TunaKit 1.25.0 xcframework,
verifies its SHA-256, and unpacks it to `sdk/TunaKit.xcframework`. It is a no-op
when the SDK is already present. Set `TUNAKIT_ZIP=/path/to/TunaKit.zip` to use a
local archive instead of downloading.

Then build, test, and install an extension:

```sh
# TunaTools
cd TunaTools
./build.sh
./test-ports.sh
./test-connection.sh
./installer --no-restart   # verify, back up, install; does not restart Tuna
./installer                # install and restart Tuna

# SpeedTest
cd ../SpeedTest
./build.sh
bash test-window.sh        # sample-data window checks; no network test
bash test-live.sh          # opt-in; uses real network data
open "Install Tuna Extension.command"   # or double-click it
```

SpeedTest installs through `Install Tuna Extension.command` (double-click in
Finder or run it); pass `--no-restart` to install without restarting Tuna.
`SpeedTest/test-live.sh` is opt-in and transfers real network data; `build.sh`
and `test-window.sh` do not run a live speed test.

Build output goes to `.build/` at the repo root and each extension's `Dist/`;
both are ignored by git. `TunaTools/build.sh` uses
`../sdk/TunaKit.xcframework/macos-arm64_x86_64` and `../.build/TunaTools` by
default, overridable with `TUNAKIT_FRAMEWORK_DIR` and `TUNATOOLS_BUILD_DIR`.
`SpeedTest/build.sh` uses the same SDK and `../.build/SpeedTest`, overridable
with `TUNAKIT_FRAMEWORK_DIR` and `SPEEDTEST_BUILD_DIR`. If the SDK is missing,
both builds run `../scripts/fetch-tunakit.sh` first.

## Where Tuna loads dev extensions

Tuna loads development extensions from:

```
~/Library/Application Support/Tuna/ExtensionsDev
```

`TunaTools/installer` copies the built extension framework there and keeps
backups under `~/Library/Application Support/Tuna/ExtensionsBackups`.
`SpeedTest/Install Tuna Extension.command` installs `SpeedTestExtension.framework`
there, keeps timestamped backups alongside it, and restarts Tuna unless run with
`--no-restart`. Installing or restarting Tuna is never required to build or run
the tests.

## Known issues

- `TunaTools/test-ports.sh` currently fails with `PortsError.protectedProcess`
  (pre-existing): the Python `http.server` fixture runs from a `.app` bundle
  path, so the development-process safety check refuses to stop it. Because
  `TunaTools/build.sh` runs that test, it currently stops at that step.
