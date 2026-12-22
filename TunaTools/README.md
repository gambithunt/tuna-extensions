# TunaTools

| Command | Opens | Keys |
| --- | --- | --- |
| `ports` | Listening ports | ↑↓ select, ↩ open, ⌘C copy, ⌘⌫ stop |
| `connection` | Connection tab | Tab devices, 1–4 copy, ↑↓ select, ↩ copy |
| `lan` | Devices tab | ↑↓ select, ←→ choose action, ↩ run, ⌘C copy IP, ⌘R scan |
| `hogs` | Memory and CPU by app | ↑↓ select, →← processes, Tab sort, ⌘⌫ quit |
| `storage` | Drives tab | Tab cleanup, ↑↓ select, T speed test, ⌘E eject, ⌘O open |
| `cleanup` | Cleanup tab | ↑↓ select, Space or click tick, →← contents, ⌘A all, ⌘⌫ delete |
| `media` | Clip inspector | Arrows or 1–4 choose, ↩ start, ⌘. stop, ⌘O open, ⌘C copy specs |

Escape backs out, then closes. Video and audio files in Tuna also get an
**Inspect Media** action. `media` needs ffmpeg (`brew install ffmpeg`).

## video to prompt

Select one screen recording in Finder. Use **Stage in Tuna** (the default
shortcut is ⌘Esc), then choose **video to prompt**. To open the
confirmation directly, set a Tuna custom hotkey with **Current Finder Selection**
as the subject and **video to prompt** as the action. Direct Finder
selection uses Tuna's Finder Automation permission.

The confirmation shows the filename, duration, and report location. Choose
**Generate Report** to transcribe English narration and select screenshots.
**Cancel** stops a running job. **Open Prompt** opens the Markdown, and
**Reveal Report** locates the folder containing the transcript and screenshots.
TunaTools saves a numbered report folder if the default name is taken.

The action runs offline with its bundled FFmpeg, Whisper, and full English
`base.en` model. The first build requires Xcode and CMake and caches source archives
and the model under `../.build/VideoPrompt`. It can reuse an existing verified
`ggml-base.en.bin` from vid2prompt or the path set in `VIDEO_PROMPT_MODEL`.

## What the newer tools will and won't do

- **cleanup** deletes permanently, after a confirmation. `CleanupRules` is the only
  gate and runs again right before each deletion. It allows Xcode DerivedData and
  device support, npm/Bun/Homebrew downloads, and `node_modules` and `.build`
  folders under `~/Documents/code` (fixed for now: `CleanupRules.live` in
  `Sources/Cleanup.swift`). It refuses symbolic links and any folder with
  files tracked by git. Docker uses `image prune --all` and `builder prune`, never
  volumes.
- **hogs** asks apps to quit normally and sends SIGTERM to other programs, after
  checking each is still the same process. macOS and Tuna are protected.
- **storage** speed tests write one hidden temporary file (up to 4 GB) and remove it.
- **lan** sends one small UDP packet to each address on home-sized networks (/24 or
  smaller) and listens for Bonjour. Without Local Network permission for Tuna, macOS
  hides some devices. Hardware addresses already seen are kept in Tuna's preferences.
- **media** only reads the original and never overwrites a file.

## ports and connection

**ports** discovers listening ports and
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
./test-tools.sh                   # hogs, storage, cleanup, devices, media
./test-video-prompt.sh VIDEO REPORT_DIRECTORY # exercise the bundled tools on a recording
./test-window.sh                  # GUI integration: every window (needs an unlocked Mac)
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
`--ports`, `--connection`, `--lan`, `--hogs`, `--storage`, `--cleanup`, `--media`
and `--video-prompt /absolute/path/to/recording.mov` for window checks.
Opening the preview app directly shows the **video to prompt** file picker.

The installer backs up an existing framework outside `ExtensionsDev` under
`~/Library/Application Support/Tuna/ExtensionsBackups`, verifies signatures
before and after copying, and installs only `TunaToolsExtension.framework`.

To uninstall, quit Tuna and remove the installed framework:

```sh
rm -rf "$HOME/Library/Application Support/Tuna/ExtensionsDev/TunaToolsExtension.framework"
```

Then reopen Tuna. Existing backups are retained separately.
