# Runtime diagnostics — 1.1.3 (10)

Implemented on `ios-custom`, based on `2e32153cd5`. Validation date: 2026-12-29.

The connection editor exposes **复制脱敏诊断日志 / Copy redacted diagnostic log** below a failed connection message. Settings → Diagnostics retains the original offline checks and adds the current runtime events, explicit combined report copying, and clearing. All controls use the existing themed list/card surfaces. Reports are copied only after an explicit tap while the application is active.

## Privacy contract

`DiagnosticReport` retains its original exact nine fields. Only its version/build constants change.

`Core/RuntimeDiagnostics.swift` stores up to 80 events in a fixed-size in-memory ring. `NSLock` protects sequence allocation, insertion, clearing, and snapshots. Clearing preserves the sequence and launch clock. Snapshots are immutable values. There is no persistence, network transmission, analytics SDK, exception text, hashing of private values, absolute timestamp, source identifier, filename, address, account, or credential in the runtime report.

The runtime report has exactly `app_version`, `build`, `event_count`, and `events`. Every event has these fields:

| Fields | Allowed contents |
|---|---|
| `seq` | Generated monotonically increasing positive Int; recording stops at Int.max |
| `elapsedMs` | Monotonic milliseconds since startup initialization, clamped to 0…Int32.max |
| `subsystem`, `protocolKind` | Fixed subsystem/protocol enums |
| `action`, `phase`, `outcome`, `failureCode`, `detailCode` | Fixed enums; errors reduce to typed categories |
| `httpStatus` | Optional integer in 100…599 |
| `osErrorCode` | Optional integer from a fixed URL/POSIX/OSStatus allowlist |
| `hostClass`, `schemeClass`, `portClass` | Fixed address classifications; original values are discarded |

Optional nil codes are omitted from JSON. Error classification inspects only the typed error or its domain/code, never localized text, userInfo, an underlying error, or a stack. Address classification does not resolve hosts or access the network. Numeric host typos such as a missing IPv4 dot classify as `malformedHost`; valid private IPv4 addresses classify as `ipv4Lan`. Listing sizes are buckets (`emptyListing`, 1…10 `listingSmall`, 11…100 `listingMedium`, >100 `listingLarge`), never precise file counts.

Illustrative synthetic DNS failure, without the original address:

```json
{
  "app_version": "1.1.3",
  "build": 10,
  "event_count": 1,
  "events": [{
    "seq": 4,
    "elapsedMs": 1500,
    "subsystem": "network",
    "protocolKind": "webdav",
    "action": "options",
    "phase": "connect",
    "outcome": "fail",
    "failureCode": "offline",
    "osErrorCode": -1003,
    "hostClass": "malformedHost",
    "schemeClass": "http",
    "portClass": "custom",
    "detailCode": "dnsNotFound"
  }]
}
```

Markdown contains a summary table and the JSON. The full report concatenates the original offline report and this runtime report as separate sections, preserving the offline JSON schema.

## Actual adapter coverage

- HTTP transport: all six HTTP source kinds; request validation, OPTIONS/PROPFIND/HEAD/read/upload responses, HTTP statuses, preemptive Basic and Basic/Digest challenge handling, accepted/blocked redirects, raw URL error codes before business-error mapping, download/upload/stream failures.
- HTTP provider: connection-test completion/failure, advisory OPTIONS fallback, trailing-slash normalization, WebDAV XML parse failure/success and listing buckets, OPDS/media-server list results, and media-server identity parse phases.
- SMB provider: connection/echo completion/failure, share enumeration, connection-test completion/failure, directory-list completion/failure, listing buckets, POSIX classification before mapping where available.
- Shared music/video session: engine open, actual decode/play transition, playback errors and automatic engine fallback. AVPlayer additionally captures its error/status numbers before mapping. No playback position or media name is included.
- Backup: export, restore and archive validation failures/successes; passwords, payloads and archive names never enter the recorder.

## Local verification

- WSL Ubuntu 24.04, Swift 6.1.2: `swift test -Xswiftc -warnings-as-errors` — **443 tests, 4 skipped, 0 failures, 0 warnings**. The original 430 methods remain; 13 runtime-diagnostics methods were added.
- The existing skips are two Apple Compression Deflate cases and two legacy Chinese/GB18030 encoding cases unavailable on this Linux host. No new test is skipped.
- `python scripts/verify-ios.py` and `python -S scripts/verify-ios.py` — PASS, including the new runtime field/privacy/concurrency/adapter/UI gates; 710 bilingual keys, matching placeholders, no duplicate keys, and all five exact reading labels retained.
- `bash -n` — PASS for all three shell scripts individually.
- `swiftc -frontend -parse` — PASS for all 158 App/Core/Test Swift files.
- `git diff --check` — PASS.
- Target warnings-as-errors, all three pinned `xcodebuild -list` flags, `Config/Package.resolved` and `Config/PlaybackVendor.json` remain unchanged.

This is Windows/WSL verification, not an iOS build or device acceptance result. macOS Xcode compilation, actual theme/clipboard checks, real network diagnosis and device playback/backup acceptance remain for the parent engineer's Codemagic build and device run. No push, Android work or ADB operation was performed.
