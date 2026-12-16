# Tuna extensions

Personal extensions for [Tuna](https://github.com/tunaformac/Tuna), a macOS launcher.

## Extensions

| Extension | Folder | Tuna commands | What it does |
| --- | --- | --- | --- |
| TunaTools | `TunaTools/` | `ports`, `connection` | **ports** lists TCP listening sockets and lets you open, copy, or stop a verified development process. **connection** shows a live snapshot of active interfaces, public IP, default route/gateway, DNS, and bounded gateway/internet ping checks. |
| SpeedTest | `SpeedTest/` (coming) | `speedtest` | Network speed test extension. |

Each extension has its own README with details on behavior, permissions, and
testing.

## Requirements

- macOS 26 or later
- Tuna 0.118 or later
- TunaKit 1.25 or later (pinned and fetched by `scripts/fetch-tunakit.sh`)

## New Mac setup

```sh
git clone <repo-url> ~/Documents/code/tuna-extensions
cd ~/Documents/code/tuna-extensions
scripts/fetch-tunakit.sh
```

`scripts/fetch-tunakit.sh` downloads the pinned TunaKit 1.25.0 xcframework,
verifies its SHA-256, and unpacks it to `sdk/TunaKit.xcframework`. It is a no-op
when the SDK is already present. Set `TUNAKIT_ZIP=/path/to/TunaKit.zip` to use a
local archive instead of downloading.

Then build, test, and install an extension:

```sh
cd TunaTools
./build.sh
./test-ports.sh
./test-connection.sh
./installer --no-restart   # verify, back up, install; does not restart Tuna
./installer                # install and restart Tuna
```

Build output goes to `.build/` at the repo root and each extension's `Dist/`;
both are ignored by git. `TunaTools/build.sh` uses
`../sdk/TunaKit.xcframework/macos-arm64_x86_64` and `../.build/TunaTools` by
default, overridable with `TUNAKIT_FRAMEWORK_DIR` and `TUNATOOLS_BUILD_DIR`.
If the SDK is missing, the build runs `../scripts/fetch-tunakit.sh` first.

## Where Tuna loads dev extensions

Tuna loads development extensions from:

```
~/Library/Application Support/Tuna/ExtensionsDev
```

Each `./installer` copies the built extension framework there, keeping backups
under `~/Library/Application Support/Tuna/ExtensionsBackups`. Installing or
restarting Tuna is never required to build or run the tests.
