# Connection implementation

## Changed files
- `Sources/Connection.swift` — self-contained `ConnectionWindow.showFromLauncher()`, Liquid Glass dashboard, model, native interface/route inspection, bounded HTTPS/DNS/ping checks, cancellation and stale-generation isolation.
- `Tests/ConnectionTests.swift` — address, route/ping/DNS fixtures (including NOERROR no-answer and NXDOMAIN), bounded process timeout, cancellation/stale-result checks, deterministic public-IP success→failure injection, stale-summary clearing, and opt-in real diagnostics.
- `test-connection.sh` — compiles only the owned source and tests, runs them, and rings the terminal bell.

## API
- `@MainActor public final class ConnectionWindow`
- `@MainActor public static func showFromLauncher()`
- `@MainActor public final class ConnectionModel`
- `ConnectionDiagnostics` parsing and bounded native helpers

The dashboard reports the default-route-selected active interface, local IPv4/IPv6, public IP through HTTPS `api.ipify.org`, default route/gateway reachability, system-configured DNS via `dig`, and packet-limited latency/loss. IPv6 default routes use `ping6`; IPv6-only systems honestly report the IPv4-only internet probe as unavailable. Public-IP requests use an ephemeral session with request/resource bounds and accept only HTTP 2xx plus a validated IP body. Refresh clears prior summary values immediately.

## Commands/results
- `./test-connection.sh` — passed all parser, timeout, cancellation, stale-result, and injected success/failure tests.
- `CONNECTION_REAL=1 ./test-connection.sh` — passed and printed bounded live outcomes: DNS, gateway, and internet ping succeeded; api.ipify.org timed out and was reported as unavailable; no stale value remained.
- `git diff --check` — clean.

## Blockers
No known blockers. Real network results depend on the host, route, resolver, firewall, and permissions.
