# Tuna extensions

Fast, keyboard-first Mac tools that open from [Tuna](https://tunaformac.com).
Type a command, press Return, and get a native window. Press Escape and it's gone.

![The connection window](docs/images/connection.png)

*Every screenshot here uses made-up sample data.*

## What you get

There are two extensions and a skin. Install any of them.

**TunaTools**

| Type this | To do this |
| --- | --- |
| `ports` | See what's listening on your Mac, open it, or stop a dev server |
| `connection` | Check your IP addresses, router, DNS and ping |
| `lan` | Find devices on your network and connect to them |
| `hogs` | See which apps use the most memory and CPU, and quit them |
| `storage` | See your drives, test their speed and eject them |
| `cleanup` | Clear developer files that can be rebuilt |
| `media` | Inspect a video or audio file, or make a proxy from it |

It also adds two actions to files you select in Tuna: **Inspect Media** for video
and audio, and **video to prompt**, which turns a narrated screen recording into a
transcript and screenshots for an AI agent. Video to prompt runs offline.

**SpeedTest**

| Type this | To do this |
| --- | --- |
| `speedtest` | Test your internet speed with Apple's engine, or Ookla's if you install it |

**Liquid Glass skin**

A glass theme for Tuna's own window, with animated auroras. It needs Tuna Pro, but not
Xcode: **[download it](https://github.com/gambithunt/tuna-extensions/releases/download/glass-skin-v0.1.0/Liquid-Glass-Skin-0.1.0.dmg)** and open the installer. See the
[skin's guide](GlassSkin/README.md) for its settings.

![The Liquid Glass skin](docs/images/glass-skin.png)

## Install with an AI agent

Paste this into Claude Code, Codex, or any agent that can run commands on your Mac:

```text
Install the Tuna extensions from https://github.com/gambithunt/tuna-extensions on this Mac.

1. Check the requirements: macOS 26 or later, Tuna 0.118 or later in /Applications,
   and Xcode. TunaTools also needs CMake. The Liquid Glass skin needs Tuna 0.121
   or later and Tuna Pro, but not Xcode. Tell me what is missing and ask before
   installing anything.
2. Ask me which I want: TunaTools, SpeedTest, the Liquid Glass skin, or a mix.
3. Clone the repo into a folder I choose. If it is already there, update it without
   discarding local changes.
4. Read README.md and the build and install scripts. Tell me briefly what the
   extensions can access, delete or stop, and wait for my OK.
5. Build what I chose:
   - TunaTools: cd TunaTools && ./build.sh
   - SpeedTest: cd SpeedTest && ./build.sh
   The first TunaTools build compiles FFmpeg and whisper.cpp, so let it finish.
6. If the build and its tests pass, install without restarting Tuna:
   - TunaTools: ./installer --no-restart
   - SpeedTest: "./Install Tuna Extension.command" --no-restart
   For the Liquid Glass skin, follow the agent steps in GlassSkin/README.md instead:
   it is a signed download, so there is nothing to build.
7. Ask me before restarting Tuna. Then tell me to approve the extension if Tuna asks,
   and to try "ports" or "speedtest". For the skin, tell me to choose "Liquid Glass"
   in Tuna's theme settings.

Do not use sudo, change security settings, or run the cleanup tool. If a step fails,
show me the error instead of working around it.
```

## Install it yourself

You need:

- macOS 26 or later
- Tuna 0.118 or later
- Xcode, except for the Liquid Glass skin
- Tuna Pro and Tuna 0.121 or later, for the Liquid Glass skin only
- CMake, for TunaTools only: `brew install cmake`
- ffmpeg, only if you want `media`: `brew install ffmpeg`

Get the code:

```sh
git clone https://github.com/gambithunt/tuna-extensions.git
cd tuna-extensions
```

Install TunaTools:

```sh
cd TunaTools
./build.sh
./installer
```

Install SpeedTest, starting again from the `tuna-extensions` folder:

```sh
cd SpeedTest
./build.sh
"./Install Tuna Extension.command"
```

For the Liquid Glass skin, [download it](https://github.com/gambithunt/tuna-extensions/releases/download/glass-skin-v0.1.0/Liquid-Glass-Skin-0.1.0.dmg), open
the installer, then choose **Liquid Glass** in Tuna's theme settings. To build it
instead, see the [skin's guide](GlassSkin/README.md#build-it-yourself).

The installers restart Tuna. Add `--no-restart` to do that yourself later. If Tuna
asks whether to trust the extension, approve it, then type `ports` or `speedtest`.

The first TunaTools build takes a while: it downloads and compiles FFmpeg and
whisper.cpp, and downloads a speech model. Later builds reuse them.

**To update** the extensions, run `git pull`, then build and install again. For the skin,
download the newer version and open its installer.

**To uninstall**, quit Tuna, delete the extension's `.framework` from
`~/Library/Application Support/Tuna/ExtensionsDev`, and reopen Tuna.

## A closer look

Each window shows its own shortcuts along the bottom.

### ports

Your newest servers come first. Press Return to open one in the browser, ⌘C to copy
its address, or ⌘⌫ to stop it. It only stops development programs you own.

![The ports window](docs/images/ports.png)

### lan

Use ← and → to choose what to do with a device, then press Return.

![The devices list](docs/images/lan.png)

### hogs

Press Tab to switch between memory and CPU, and → to see an app's processes.

![The hogs window](docs/images/hogs.png)

### storage and cleanup

Press T to test a drive and see which video formats it can keep up with. Press Tab
to switch to cleanup.

![The storage window](docs/images/storage.png)

![The cleanup window](docs/images/cleanup.png)

### speedtest

Press Tab to switch between Apple and Ookla.

![The speedtest window](docs/images/speedtest.png)

The [TunaTools](TunaTools/README.md) and [SpeedTest](SpeedTest/README.md) guides
cover every shortcut and limit.

## Before you install

Extensions run inside Tuna with your permissions, so look through the source first.

- **cleanup deletes permanently**, not to the Trash. It always asks first. It looks for
  projects only in `~/Documents/code`, so if yours are elsewhere it won't find their
  `node_modules` and `.build` folders.
- **ports** and **hogs** can stop running programs.
- **storage** speed tests write a temporary file of up to 4 GB, then remove it.

## Privacy

There are no accounts and no analytics. These tools use the network:

- **connection** asks `api.ipify.org` for your public IP, pings your router and
  `1.1.1.1`, and looks up `example.com`.
- **lan** contacts addresses on your local network and listens for devices that
  announce themselves. It remembers their hardware addresses on your Mac only.
- **speedtest** transfers data with Apple's or Ookla's servers, under their terms.

## For developers

`build.sh` runs each extension's tests. These run separately:

```sh
TunaTools/test-window.sh       # opens every window; needs an unlocked Mac
SpeedTest/test-window.sh       # the same for speedtest, with sample data
SpeedTest/test-live.sh         # a real speed test; uses data
scripts/screenshots/take.sh    # retakes these screenshots with sample data
```

`scripts/fetch-tunakit.sh` downloads TunaKit 1.25.0 to `sdk/` and checks its SHA-256.
The builds run it when needed; set `TUNAKIT_ZIP` to use a local copy. Build output goes
to `.build/` and each extension's `Dist/`, which git ignores. To change those locations,
set `TUNAKIT_FRAMEWORK_DIR`, `TUNATOOLS_BUILD_DIR` or `SPEEDTEST_BUILD_DIR`.

The extension installers check the signature, back up the version you have, and copy the new one
to `~/Library/Application Support/Tuna/ExtensionsDev`.

## License

[MIT](LICENSE). This is an unofficial project, not made by Tuna.

TunaKit is proprietary and downloaded separately. The TunaTools build bundles FFmpeg
(LGPL 2.1) and whisper.cpp (MIT), and copies their licenses into the extension.
