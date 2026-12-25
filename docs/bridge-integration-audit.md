# Bridge feature integration audit

This document tracks a feature-by-feature integration of Bridge-Android into PlusVpn. The goal is to add usable capabilities while preserving the existing FlClash/Concord runtime and its Android VPN service. A UI entry alone does not count as an implementation.

Reference project: https://github.com/m4hdisa/Bridge-Android
Reference revision: main (audited 2026-12-25)
PlusVpn integration branch: `feature/global-fa-en-localization`

## Protocol support correction from the Concord reference

Concord's published protocol list already overlaps substantially with Bridge and includes VLESS REALITY, xhttp, VMess, Trojan, Shadowsocks, Hysteria2, TUIC and many additional protocols. This means PlusVpn should not automatically add sing-box/Xray just to duplicate protocol names. The remaining work is exact interoperability (URI parsing, query flags, transport/security combinations, VLESS Encryption, mKCP, fragmentation and Xray-specific server behavior) plus real connection tests against compatible endpoints. A listed protocol is not proof every Bridge config variant is supported.

## Existing PlusVpn foundation

- Flutter application and shared UI across Android, Windows, macOS and Linux.
- Concord core and current profile/configuration pipeline.
- Android `SystemVpnService` and `ServiceStateMachine` own TUN lifecycle, consent, app exclusions and start/stop recovery.
- Existing profile import supports links, QR, subscriptions and profile editing.
- Existing dashboard, proxy groups, traffic/logs, Quick Settings and Android per-app access controls.
- Existing Tailscale/mesh integration is part of Concord's core and must not be conflated with a consumer VPN exit service.

## Bridge feature parity matrix

| Feature | Bridge implementation dependency/behavior | PlusVpn integration direction | Platform | Status |
|---|---|---|---|---|
| Core profile protocols | sing-box and Xray; VLESS/Reality/Vision/xhttp, VMess, Trojan, Shadowsocks, Hysteria2, TUIC | Concord already advertises broad support including VLESS REALITY/Vision, xhttp, VMess, Trojan, SS, Hysteria2, TUIC and many additional protocols. Prioritize Bridge-format URI/JSON compatibility and server-side variant tests; add another engine only for a proven runtime gap | Android + desktop | Partial core coverage; parity audit |
| Free WARP | Aether/MASQUE, HTTP/3 and HTTP/2 paths, TLS fragmentation and IPv6 recovery | New engine adapter and service lifecycle contract; never replace Concord's service | Android first; desktop feasibility separate | Audit |
| WARP recovery | retry/route switching and recovery logic | Port behavior only after tests against current Android network changes, VPN consent and service restarts | Android | Audit |
| WARP country exits via Psiphon | Psiphon SDK/core and country relay choices | Evaluate API, supported countries, binary/license provenance and privacy; don't promise country choice until upstream confirms it | Android first | Audit |
| Firefox VPN | Arman VPN engine and Mozilla proxy/account flow, quota and region selection | Separate provider module; browser proxy service/account flow is not automatically system-wide VPN | Android first; desktop/browser integration separate | Audit |
| SNI finder | network probing and server candidate discovery | Safe scan UI + bounded probing, user consent, timeout/rate limits and result validation | Android + desktop | Audit |
| Full VPN / per-app routing | Bridge VPN service | Reuse PlusVpn's existing Android service and app-selection controls; do not ship a second competing `VpnService` | Android | Architecture |
| Auto fastest server / failover | periodic ping, ranking and reconnect/switch strategy | Reuse profile node testing; add opt-in health policy, hysteresis and backoff to avoid flapping | Shared logic; platform engine-specific | Audit |
| Iran direct routes | curated routing rules | Add optional, versioned ruleset with clear source, update signature and user-editable overrides | Android + desktop | Audit |
| Fake-IP DNS | engine-specific DNS modes | Validate against Concord's DNS/Fake-IP implementation and leak behavior before exposing engine-specific setting | Android + desktop | Audit |
| Subscription traffic/days and node sorting | subscription metadata + ping | Extend profile metadata only when protocol/provider actually exposes it; ping sorting uses current delay-test infrastructure | Shared | Audit |
| Live IP/country/city, speed and map | remote IP/geolocation providers + map view | Add privacy-aware dashboard card; disclose external lookup and avoid sending data without user action/consent | Shared | Audit |
| QR/link/config sharing | profile import/export and QR | Prefer existing PlusVpn profile pipeline; add interoperability tests for Bridge URI formats | Shared | Partial existing |
| Quick Settings tile | Android tile/service bridge | Extend existing tile to select/launch an engine only after engine lifecycle integration | Android | Existing tile; extend |
| Engine logs | sing-box/Xray/Aether/Psiphon log sources | Normalize structured logs into existing log UI; redact credentials, URLs with secrets and account tokens | Android + desktop | Audit |
| Secure engine updates | checksum/signature and pinned release metadata | Signed manifest, hash verification, rollback, version pinning and SBOM; no arbitrary executable download | Android + desktop | Audit |

## Integration rules

1. Preserve Concord and FlClash features; engine choice is additive and explicit.
2. Keep provider-specific engines behind a common interface: availability, validate config, start, stop, status, metrics, logs, health check and version.
3. Only one owner may control Android's VPN/TUN at a time. Engine adapters must integrate with the current service state machine, foreground notification and Android consent flow.
4. A feature is marked implemented only after engine binaries are built for supported ABIs, runtime wiring exists, failure/stop/restart paths are tested, and CI/build artifacts are verified.
5. Keep credentials and account tokens out of logs, crash reports, telemetry, QR codes and exported diagnostics by default.
6. Third-party binaries require source provenance, reproducible/pinned download, checksum/signature verification, license inventory and update/rollback strategy.
7. For Windows, Android-only `VpnService`/JNI components cannot be copied directly; use a Windows-specific tunnel/provider or a documented browser/system proxy mode.

## License and attribution gate

Bridge is GPL-3.0-or-later and has its own `ADDITIONAL-TERMS.md`. If Bridge application code is copied, modified or distributed as part of PlusVpn, preserve its required notice verbatim in source README, release/download page and app About/licence screen:

> Based on Bridge by m4hdisa: https://github.com/m4hdisa/Bridge-Android

Also state that PlusVpn is a modified, unofficial version and use its own name/icon. Each bundled engine (sing-box, Xray, Aether, Psiphon, Arman VPN and others) retains its own license and terms. This audit document does not grant permission to redistribute proprietary/provider SDKs or binaries.

## Delivery sequence

- [ ] P0: complete source, license, binary provenance, API and platform audit; add automated parity checklist.
- [ ] P1: shared engine/provider abstraction and lifecycle tests without changing current Concord path.
- [ ] P2: protocol URI/config interoperability tests against Bridge's supported URI/query/JSON variants; add verified missing protocol variants (not duplicate protocols Concord already supports).
- [ ] P3: Android WARP engine proof-of-concept using existing VPN service ownership; test start/stop, network switch, recovery and no-leak behavior.
- [ ] P4: Psiphon/WARP country provider after API and redistribution review.
- [ ] P5: Firefox VPN account, quota, relay and browser/system scope implementation after provider access review.
- [ ] P6: SNI finder, health ranking, failover, live IP/metrics/map, secure engine updates.
- [ ] P7: desktop-specific equivalents, localization, accessibility, privacy review and release validation.

## Acceptance criteria

- Existing Concord connection, profile import, app routing, TUN consent, Quick Settings and Windows builds remain green.
- Engine start/stop/reconnect and Android network-change tests pass; no duplicate VPN service ownership.
- Configs with invalid, unsupported or malicious fields fail closed with localized, actionable errors.
- No UI claims a provider is connected or available until its runtime reports a verified state.
- Release notes and About/licence text reflect actual included components and required notices.
