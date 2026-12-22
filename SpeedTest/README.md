# speedtest for Tuna

Open Tuna, type **speedtest**, and press Return. A native SwiftUI window starts
the test and shows live throughput, a graph, download, upload and idle latency.
Use **Stop**, **Run again**, **Copy results**, or the **…** button for diagnostics
and responsiveness under load. Press **Tab** to switch between Apple and Ookla (a running test restarts on the
other engine), or **Escape** to dismiss the window and stop the test. Native window-control buttons are hidden.

The window uses Apple's Liquid Glass APIs and requires macOS 26 or newer.
The extension targets Tuna 0.118 and TunaKit 1.25.0. It runs locally; no extension
store or paid service is required.

## Engines

**Apple** works immediately using macOS's `/usr/bin/networkQuality`. It tests
download and upload sequentially, with a 60-second engine limit and a 150-second
watchdog. Progress comes from the tool, without simulated readings or percentages.

To compare the same engine in Terminal:

```sh
/usr/bin/networkQuality -s -v -M 20
```

**Ookla** is optional. Choose it in the window and follow the setup card: with
Homebrew it opens Terminal to install the official Speedtest CLI, otherwise it
links to <https://www.speedtest.net/apps/cli>. Run `speedtest` once in Terminal
to review Ookla's terms. The extension checks
`/opt/homebrew/bin/speedtest` and `/usr/local/bin/speedtest`. For another location,
use the info button and **Choose Ookla executable…**. This expects the official
Ookla CLI with JSON progress support, not the Python `speedtest-cli` package.
The extension never accepts Ookla's agreements for you.

Tests transfer real data. The engines use different servers and methods, so their
results may differ. Run them one at a time.

## Build and install

Run `./build.sh`, then double-click **Install Tuna Extension.command**. The
installer checks the signature, backs up an existing copy, installs to
`~/Library/Application Support/Tuna/ExtensionsDev/SpeedTestExtension.framework`,
and restarts Tuna. If needed, enable Speed Test in Tuna's Sources settings.

The build also produces `Dist/Speed Test.app`, a standalone version of the same
window. It opens ready to test; running it with `--run` starts immediately.
`--preview` displays clearly labelled sample data without using the network.

`build.sh` compiles the binaries, signs them locally, and runs parser and bundle
loading checks. The latter uses Tuna's installed framework when present.
It uses the repo-wide `../sdk/TunaKit.xcframework/macos-arm64_x86_64` SDK and
`../.build/SpeedTest` build cache by default. If the SDK is missing, `build.sh`
runs `../scripts/fetch-tunakit.sh`, which downloads the pinned official SDK and
verifies its SHA-256. Xcode command line tools are required.
`TUNAKIT_FRAMEWORK_DIR` and `SPEEDTEST_BUILD_DIR` can override SDK/build locations.

For an opt-in real network integration test, run `bash test-live.sh`. It checks
cancellation, immediate restart, both live measurement phases, graph samples and
final results. It consumes network data.

`bash test-window.sh` checks keyboard focus, hidden window controls, Escape
dismissal and reopening, using sample data without a network test.

To uninstall, quit Tuna, move the installed framework out of ExtensionsDev, and
reopen Tuna. The source and standalone app can be retained independently.
