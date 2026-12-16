# TunaTools integration review

## Status

Packaging and integration scaffolding is complete. Worker sources are now
present and were reviewed without modification, but compiler integration is
blocked by Swift compiler failures in those owned worker files, so no framework
or GUI integration run could complete.

## Required worker follow-up

Before `./build.sh` can run, provide the owned-by-worker files:

- `Sources/Ports.swift`
- `Sources/Connection.swift`
- `Tests/PortsTests.swift`
- `Tests/ConnectionTests.swift`

The packaging assumes the required public entry points are exactly
`@MainActor PortsWindow.showFromLauncher()` and
`@MainActor ConnectionWindow.showFromLauncher()`. The worker tests are typechecked
when present; their source files are not modified here.

The controlled fixture test is independent and passed discovery and shutdown of
an actual local listening TCP port. `build.sh` and `./test-connection.sh` remain
blocked at worker compilation. Reported compiler diagnostics are:

- `Sources/Ports.swift:65`: Swift fails to produce a diagnostic around
  `withTaskCancellationHandler`.
- `Sources/Connection.swift:85`: Swift fails to produce a diagnostic around the
  `parseDNS` expression.

`git diff --check` and shell syntax checks pass. The GUI test was not run while
worker compilation is blocked. Window integration cleanup now closes the visible
newly reopened window rather than selecting the stale closed instance. No
SpeedTest files were changed, and no install or restart was run.
