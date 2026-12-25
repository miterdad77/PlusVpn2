# Aether Android core integration notes

## Current implementation boundary

PlusVpn2 now has an Android process owner for Aether and an ABI build script. The owner deliberately does not start a second Android VPN/TUN service: the existing Android VPN service remains the only system VPN service.

Aether's upstream CLI currently exposes a local SOCKS5 proxy and protocol/scanning flags. A usable end-to-end feature still needs an explicit profile/config model, service start/stop wiring, a protected/direct network strategy that avoids routing Aether's own transport back into its tunnel, listener readiness and failure reporting, plus packaged companion binaries/configuration for features such as Tor/Psiphon. Do not expose a user-facing “Aether connected” state until those pieces and device-level connectivity tests are in place.

## Implementation plan and acceptance gates

This is a dependency-ordered checklist. Keep the feature in an experimental/not-connected state until the end-to-end gate passes.

### Gate 1 — Profile and process contract
- [ ] Define a typed Aether profile/config model, validation rules, and deterministic mapping to CLI arguments; avoid shell-string argument construction.
- [ ] Establish executable path, private working directory, config/log location, and supported ABI behavior for installed APKs.
- [ ] Add tests for invalid config, missing binary, argument mapping, and startup errors.

**Accept when:** a valid profile can produce a documented launch contract and invalid profiles fail before process launch.

### Gate 2 — Service lifecycle and network isolation
- [ ] Integrate Aether start/stop with the existing VPN service/run lifecycle; do not create a second Android VPN/TUN service.
- [ ] Ensure stop, revoke, service destruction, failed startup, and unexpected child exit all clean up the child and invalidate stale state.
- [ ] Select and implement the Android network protection/binding strategy so Aether's upstream connections bypass the app tunnel. Document API-level limitations and fallback behavior.
- [ ] Add lifecycle/race tests covering concurrent start, stop-during-start, and cleanup after exceptions.

**Accept when:** lifecycle tests show one owned process at most, no leaked child after teardown, and upstream transport is not routed back into Aether's own local proxy/tunnel.

### Gate 3 — Proxy readiness and user-visible state
- [ ] Detect SOCKS listener readiness with a bounded timeout rather than treating Process.start() as connected.
- [ ] Surface startup timeout, immediate exit, and relevant stderr/stdout diagnostics in a user-actionable error state.
- [ ] Monitor child exit after readiness and transition state back to disconnected/failed.
- [ ] Connect the local listener to the app's supported traffic-routing/configuration path; validate DNS and proxy routing.

**Accept when:** UI reports connected only after listener readiness and a working route, and reports failure/disconnection promptly when the process exits.

### Gate 4 — Packaging and end-to-end validation
- [ ] Verify all intended Android ABIs, executable permissions, native library extraction/loading behavior, and 16 KB page compatibility in the actual APK.
- [ ] Add Android instrumentation/device test for start → listener ready → real outbound request through Aether → stop → clean restart.
- [ ] Test network change, VPN revoke, process crash, and startup timeout on a supported device/API matrix.
- [ ] Save CI links and APK artifact details; distinguish successful compilation from runtime connectivity validation.

**Accept when:** test evidence demonstrates real traffic through Aether and clean teardown/restart on a real device or documented emulator setup. Process-wrapper tests alone do not satisfy this gate.

### Gate 5 — Release compliance
- [ ] Review upstream Aether AGPLv3 obligations for the app's distribution and interaction with the repository's GPLv3 license.
- [ ] Include required license notices, corresponding source availability/source offer, and release documentation before shipping bundled binaries.

**Accept when:** release materials and source compliance are reviewed; do not assume the submodule alone fulfills distribution obligations.

## Current test boundary

The current AetherProcessTest.kt tests process ownership/output/stop, restart after an unexpected child exit, and the bounded TCP listener probe using /bin/sh plus a local test socket. AetherProcess now reaps the previous process and output-reader bookkeeping before a replacement start, and exposes awaitListenerReady() to detect a listening TCP socket or fail when the child exits/times out. The readiness helper is not yet wired into VpnService/ManagedRuns and only proves that a TCP listener accepts connections; it does not prove that the listener belongs to the expected Aether instance or that traffic reaches the Internet. These are process-wrapper tests only: they do not test the actual Aether binary, SOCKS readiness, Android network protection, VPN routing, or Internet connectivity. VpnService.kt and ManagedRuns.kt currently own the app's existing VPN/TUN lifecycle and are not yet wired to Aether lifecycle/readiness. The Android ABI build script and process owner are groundwork, not a finished user-facing feature.

## Build the Android executable

Initialize the upstream source submodule and install Rust/Cargo plus Android NDK:

```bash
git submodule update --init --recursive aether
cd android
ANDROID_NDK_HOME=/path/to/android-ndk bash compile-aether.sh
```

By default the script builds armeabi-v7a, arm64-v8a and x86_64. To build only one ABI (as CI does):

```bash
AETHER_ABIS=arm64-v8a ANDROID_NDK_HOME=/path/to/android-ndk bash compile-aether.sh
```

The executable is staged as android/app/src/main/jniLibs/<abi>/libaether.so so Android packages it in the app's native library directory. The script uses API 29 NDK clang, enables 16 KB max/common ELF page sizes, and rejects an unexpected dynamic dependency on libc++_shared.so.



## Protected egress bridge groundwork (2026-12-26)

The Android service module now contains `ProtectedSocksProxy`, a loopback-only SOCKS5 CONNECT bridge intended to be Aether's `--upstream`:

- It binds only to `127.0.0.1` on an ephemeral port and generates per-instance SOCKS username/password credentials. The URL is exposed as `socks5h://user:password@127.0.0.1:<port>`; clients without the credentials are rejected.
- For each CONNECT request, it resolves the requested hostname through a caller-supplied resolver, creates a new TCP socket, calls the injected Android protection callback before `connect()`, and relays both directions.
- The DNS resolver is mandatory; production wiring must supply a resolver tied to the selected physical/underlying Android `Network`, not the default process resolver.
- UDP ASSOCIATE is explicitly rejected. The only supported Aether transport with this bridge is MASQUE over HTTP/2, selected using `--masque --h2 --upstream <upstreamUrl>`. Do not launch Aether in its default HTTP/3/QUIC mode through this TCP-only bridge.

Unit tests cover authenticated SOCKS negotiation, domain resolution injection, a real local TCP echo through CONNECT, the ordering of `protect(socket)` before `connect()`, rejection of invalid credentials, and explicit UDP rejection.

This is not yet a production integration: `ProtectedSocksProxy` is not started/stopped by `VpnService` or `ManagedRuns`; no Android `Network` selection/binding implementation is wired; and the Aether SOCKS listener is not yet connected to the existing Clash/Core traffic-routing configuration. Consequently it does not yet prove that Aether can reach the Internet on-device or that app traffic is routed through Aether. The remaining work is to add a service-owned runtime that supplies `VpnService.protect(Socket)` and underlying-network DNS/binding, owns both proxy and child lifecycle, then adds Aether as an outbound to the existing core routing path and verifies end-to-end traffic.

The app repository now pins the Aether submodule gitlink to upstream commit `7c37ea50b6c6e729772a449b53c22b53cbc03511`, not merely the new URL. This matters because changing `.gitmodules` alone would leave the old submodule commit reference in the app tree.

## License review

The upstream Aether repository declares **GNU AGPLv3**. PlusVpn2's repository declares **GNU GPLv3**. Before distributing an APK that bundles the Aether executable, verify the combined distribution's license notices and source-code offer/compliance obligations; include the corresponding Aether source and license in the release materials. The submodule pins the source in the app repository history, but that alone is not a user-facing compliance notice or source offer.


## Verified upstream Aether contract (2026-12-26)

The upstream submodule URL is now the canonical `https://github.com/CluvexStudio/Aether.git`. The previous `patterniha/Aether` URL no longer resolves. The upstream source was checked directly:

- Cargo package: `aether`; the executable target is `aether`; the crate also builds as `cdylib` and `staticlib`.
- CLI listener: `--bind <addr>`; default SOCKS5 address is `127.0.0.1:1819`. The equivalent environment variable is `AETHER_SOCKS`.
- Persistent state/config base: `--config <path>` / `AETHER_CONFIG`; default is `aether.toml` relative to the process working directory.
- Non-interactive protocol and scan selection are supported by `--masque`, `--wg`, `--gool`, `--mim`, and `--scan <mode>`; IP selection supports `-4`, `-6`, and `--dual`.
- The CLI parser applies these flags to the Aether settings layer; passing a structured argv list to `ProcessBuilder` is appropriate and shell concatenation is unnecessary.
- The upstream Rust library exports a C ABI, including `aether_core_start`, job poll/cancel/free, identity open, scan, verify and tunnel operations. This is a potential integration path, but it does not by itself provide Android `VpnService.protect()` callbacks.
- Upstream documents `--mark` as setting Linux `SO_MARK` and explicitly says it needs root or `CAP_NET_ADMIN`. It must not be treated as a viable stock-Android solution without proving that the app has the required capability.

A deterministic *process-only* launch contract can therefore be formed from argv such as `--masque --balanced -4 --bind 127.0.0.1:1819 --config <private-dir>/aether.toml`. This is not an approved production launch yet: the child process's outbound sockets still need a proven route that bypasses the app's TUN. Do not mark the VPN connected or merge Aether into the existing routing path until that Android network-isolation design is implemented and tested.

The upstream Cargo manifest depends on `../quiche/quiche` and `../quiche/octets`. At the pinned upstream commit, both directories are present as ordinary tracked source directories inside the Aether repository (the upstream root has no `.gitmodules` file), so initializing the Aether submodule itself is sufficient; recursive initialization is harmless but is not required for this dependency.


## Newly verified upstream-chain compatibility blocker (2026-12-26)

The pinned Aether CLI contract and the upstream v2.5.0 documentation have now been compared against the local bridge implementation. The current `ProtectedSocksProxy` implements SOCKS5 authentication plus TCP `CONNECT` only; it deliberately refuses `UDP ASSOCIATE`. Upstream's documented transport matrix says its SOCKS5 upstream path expects UDP ASSOCIATE for all transports, while an HTTP `CONNECT` upstream is supported specifically with MASQUE over HTTP/2. Therefore, the current `socks5h://...` bridge URL is **not yet a verified compatible upstream for Aether**, even though both sides individually speak SOCKS5/TCP. Do not treat the current bridge tests as evidence that Aether can successfully use it.

Recommended next implementation step: add a separate loopback HTTP `CONNECT` upstream bridge for Aether's `--upstream http://127.0.0.1:<port>` path, with mandatory host resolution through the selected Android `Network`, socket protection/binding before connect, strict CONNECT-only parsing, bounded worker concurrency, and authenticated access if Aether's HTTP upstream contract permits it. Then launch Aether explicitly with `--masque --h2 --upstream <HTTP-CONNECT-URL>` and verify the actual pinned binary can bootstrap/register, expose its local SOCKS listener, and pass an HTTPS request end-to-end. Alternatively, implement and test full SOCKS5 UDP ASSOCIATE support; do not assume TCP CONNECT alone satisfies Aether's SOCKS upstream requirements.

Acceptance evidence must include an integration test against the actual Aether executable, not a fake SOCKS peer: successful upstream handshake, Aether listener readiness, real outbound HTTPS request through Aether, stop/restart cleanup, and a test proving upstream sockets are excluded from the PlusVpn2 VPN. Until that is done, the upstream bridge contract remains a blocker and Aether must remain experimental/not connected.
