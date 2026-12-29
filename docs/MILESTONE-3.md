# Milestone 3 — native video and music playback

Version: **1.1.0 (4)**. Implemented on `ios-custom`, based on the M2 green build
`8332e801d9`. This record separates local verification from the pending Xcode
16.4 build and device acceptance. Android source was read only; ADB was not used.

## Playback implementation

- `VideoEngineProtocol` has real AVQueuePlayer/AVPlayerLayer and official
  MobileVLCKit implementations. Automatic routing prefers software for extended
  containers/codecs; a codec failure can switch engines once. Manual system and
  software selections apply to the running session, preserving position.
- Video uses its own full-screen surface, HUD, progress preview and controls.
  Single tap toggles HUD; double tap closes; two-finger tap pauses/plays.
  Horizontal dragging seeks; edge vertical dragging changes brightness/system
  route volume; central vertical dragging changes episodes under the disabled /
  short-video / all preference. Long press temporarily changes rate, respects a
  configurable safe area and restores the prior rate. Two-finger up/down swipes
  rotate/enter PiP; pinching selects fill/fit. Rotation uses iOS 16 geometry
  requests. Fit/fill/stretch, 0.5–3x rate, audio/subtitle selections and chapters
  are connected to the engine.
- SRT/VTT and plain ASS/SSA timed text use bounded, encoding-aware parsers.
  Native SRT/VTT overlays support positive/negative subtitle delay and backwards
  seeking. Software ASS/SSA uses libass via `addPlaybackSlave`, preserving styles.
  Imported subtitle leases remain alive for playback. Manual encoding selection
  reparses the selected subtitle.
- AVPlayer's native HDR path is retained. Existing `video_tone_mapper` values
  remain readable: zero means automatic/HDR, nonzero requests system SDR Rec.709
  video composition. This maps the preference to an available iOS pipeline;
  Android-specific tone-mapping algorithms are not claimed to be identical.
- System PiP uses a retained `AVPictureInPictureController`, observes actual
  availability, restores the same video session and handles close/failure. It
  honors the player permission and `UIBackgroundModes: [audio]`. Software output
  cannot supply an AVPlayerLayer: the action explains the capability boundary
  and the system engine remains an explicit user selection.
- Music has an independent session and queue, real AVQueuePlayer playback and
  VLC fallback. Reorder/remove/clear, shuffle, repeat-one/repeat-list, favorites,
  album/artist/song sorting, saved queues/playlists and sleep timers are wired.
  CUE handles multiple files, INDEX 01, 75fps timestamps and track boundaries;
  M3U/M3U8/PLS support metadata and TextDecoder's Chinese encodings. HLS is
  recognized as a stream rather than a queue of segments.
- Music artwork reads embedded metadata, same-name/folder covers and configured
  Plex/Emby/Jellyfin/Navidrome cover endpoints. Decoding produces bounded 512px
  thumbnails. Metadata/cache data never enter diagnostics.
- `.playback` audio sessions, interruptions, unplug events and background
  preferences are handled centrally. MPNowPlayingInfoCenter includes artwork,
  metadata, position and rate. MPRemoteCommandCenter provides play/pause,
  previous/next and seeking. AVRoutePickerView supplies system output selection.
- The same music session owns the mini player. Left swipes close; right swipes
  dock; vertical swipes expand/collapse. Opening a reader hides the outer card
  by default, or shows a docked control via the preference. Audio continues;
  hidden cards install no reader gesture overlay. Video can pause/resume music
  under an explicit preference; background permission is checked on resume.
  Video restores its own brightness/idle-timer snapshot; music state updates
  never overwrite reader keep-awake. Closing both players deactivates audio
  with notification to other audio sessions.

## Resource, retry and history boundaries

- Local media retain balanced Files leases. Imported media are rechecked against
  current, non-trashed library records before resolution.
- AVPlayer's ordinary remote assets use `AVAssetResourceLoaderDelegate`, Int64
  offsets and 512KiB reads from existing providers. Cancellation and content
  information are implemented; an entire file is not downloaded first.
- VLC and authenticated HLS use a loopback-only NWListener and unguessable
  session routes. Source credentials stay inside HTTPTransport/Keychain.
  Regular files support closed/open/suffix Range requests. HLS playlists rewrite
  same-origin segment/key/variant references; segment and byte-range bodies are
  streamed with bounded buffers. Client seek/disconnect events do not become
  media/network failures. Source/account/revision changes close the session.
- No private AVURLAsset HTTP-header option, global cookie jar or TLS bypass is
  used. Cross-origin HLS references and arbitrary external playlist origins are
  rejected rather than replaying source credentials. Plain URL playlist entries
  can use an already configured WebDAV source within its approved path scope;
  token-bearing URLs are not converted into persistent queue identities.
- Each session has one monotonic retry deadline, 180 seconds after the first
  recoverable error, with probes every 3 seconds. Preparing retains the deadline;
  successful playback, pause, switching and close reset it. Timeout cancels
  pending loading and pauses. Missing/permission/auth/Range/codec errors and
  HTTP errors, including MediaServerHttpError 4xx/5xx, are excluded. A user retry
  explicitly starts a new attempt.
- Playback progress uses the existing catalog and stable ResourceIDs. Writes
  check the latest history policy inside the index actor. Hidden/trashed media,
  global history disable, media-category disable and server-category disable
  prevent recording and automatic resume. CUE resumes/completion are relative
  to the selected track. Position normalization and queue validation reject
  negative/overflow timelines. Queue persistence contains stable descriptors,
  never credential-bearing stream or cover URLs.

## Entry points and settings

The four main entries remain Library / Browse / History / Settings. The video
category opens the real video player; the music category opens song/album/artist/
favorite/playlist browsing. Local folders, authorized folders and configured
WebDAV/SMB/Plex/Emby/Jellyfin/Navidrome catalogs launch the players directly.
Directory siblings form the queue; paged media catalogs append remaining pages
under source/generation guards and a 20,000-item bound. Existing history entries
open the media at permitted saved positions. Settings have independent video
and music pages and local resets; no reader setting is repurposed.

## Official software decoder verification

Selected **MobileVLCKit 3.7.5**, the official prebuilt fallback in the blueprint.
The 4.0 candidate is pinned in the blueprint but was built with a much newer SDK;
it is not part of this project's SwiftPM graph.

| Property | Actual downloaded/parsed result |
|---|---|
| URL | `https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz` |
| Archive bytes | 232,853,416 |
| Full archive SHA-256 | `a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be` |
| Official XCFramework device slice | `ios-arm64_armv7_armv7s` |
| Original fat binary SHA-256 | `87f610632c93be4a2d0ba871b82c20eedd4266f5b1b90d57680c23e1b462c343` |
| Extracted arm64 bytes | 38,619,904 |
| Extracted arm64 SHA-256 | `c489beab7c4dbe510bdf009dfcbdbdd6c7bf84627a1e2960e6970bc0ac777a42` |
| Mach-O | arm64, MH_DYLIB, iPhoneOS LC_VERSION_MIN_IPHONEOS |
| Minimum iOS / SDK | 9.0 / 15.4 |
| Install name | `@rpath/MobileVLCKit.framework/MobileVLCKit` |
| Import | Objective-C umbrella/modulemap, `import MobileVLCKit` |

`Config/PlaybackVendor.json` is the single binary provenance record.
`scripts/prepare-vlc.py` rehashes the complete cached archive, extracts only the
device framework, verifies the fat hash, writes the exact arm64 slice and checks
Mach-O metadata. No CocoaPods or source/binary version resolution is involved.
The script runs before XcodeGen. Only the arm64 framework is linked/embedded;
the multi-platform archive and generated framework are ignored by Git.

The shared build and audit check both AMSMB2 and MobileVLCKit in the app/IPA,
actual arm64/iPhoneOS/minimum version, executable/install name, complete @rpath
dependencies and SHA-256 of the embedded VLC binary. The binary copy is not
stripped; source and embedded hashes must match. `COPY_PHASE_STRIP` and
`STRIP_INSTALLED_PRODUCT` are NO. Cached downloads are always reverified.

`Config/Package.resolved` remains unchanged. AMSMB2/libsmb2 revisions and
swift-atomics pins are retained. Warnings-as-errors remain only under the app
target; xcodebuild has no global Werror override. `xcodebuild -list` retains all
three fixed-package flags. Codemagic gets a version-specific archive cache and
90-minute cold-build allowance.

Official LGPL text is bundled as `Resources/MobileVLCKit-COPYING.txt`; provenance
and source links are included in NOTICE / THIRD-PARTY-PLAYBACK.txt.

## Local verification on 2026-12-29

- WSL Ubuntu 24.04, **Swift 6.1.2**, Swift 5 package language mode:
  `swift test -Xswiftc -warnings-as-errors` — **254 tests, 4 skipped,
  0 failures**, 0.582s test execution. This preserves the original 173 methods
  and adds **81** playback methods. Skips are two pre-existing Apple Compression
  cases, the pre-existing legacy-Chinese-codec case, and the new GB18030 test
  when the host codec is unavailable. The
  encoding test runs on Apple when that codec exists; skips are not reported as
  exercised Apple functionality.
- `swiftc -frontend -parse` is used for App/Core syntax on WSL; it does not
  type-check UIKit/AVKit/MobileVLCKit and is not an iOS build claim.
- Normal `verify-ios.py` and stdlib-only `python -S scripts/verify-ios.py`
  pass with all M1/M2/M3 gates. Both report **563 bilingual keys** and **254
  registered XCTest methods**; duplicate keys and format mismatches are absent.
  `bash -n` passes for every `scripts/*.sh`. Static checks inspect localization keys/format arguments,
  retained exact reader text, Core boundaries, engine implementations, HTTP
  isolation, retry rules, version, framework pins and build wiring.
- `prepare-vlc.py` completed against the fully downloaded official archive;
  both printed SHA-256 checks match the values above. Its output is distinct
  from the pending macOS audit of the final embedded framework.

## Pending cloud/device acceptance and explicit limits

This Windows implementation has **not** run Xcode 16.4 app type checking, linked
the final app or produced the build-4 IPA. The parent thread performs that
Codemagic step after reviewing this commit. The cloud build must run the same
254 tests with warnings-as-errors, all app Swift/Objective-C imports, both dylib
audits, lock-file checks and IPA integrity checks.

Device testing remains required for actual MP4/HLS/MKV/FLV/AVI/TS, HDR/SDR,
embedded/ASS tracks, AC3/DTS, FLAC/ALAC/OPUS and VLC DSD/APE/WMA samples; for
WebDAV Digest/SMB/server streams; and for PiP restoration, background audio,
interruptions, lock-screen seeking/artwork, output routes and reader coexistence.
The offline `playback_runtime` diagnostic intentionally remains **untested**.

Software PiP is not implemented by pretending a VLC UIView is a system player
layer. External UIKit subtitle overlays are full-screen UI; native PiP renders
the system media/embedded subtitle track. Cross-origin HLS and external URL
playlist entries require a separate explicit source policy, and currently fail
clearly. Gapless cross-engine transitions/crossfade, USB DAC exclusivity/DoP,
disc navigation, XSPF/WPL playlists and frame export are not claimed as verified
capabilities of this milestone. They were not substituted with placeholder UI.

Cloud risks to inspect: old Objective-C header import names/nonnull annotations,
XcodeGen framework search/embed flags, possible copy-phase binary mutation (the
hash gate deliberately fails in that case), AMSMB2 coexistence, native API
availability/deprecation warnings and actual compressed IPA size. The selected
framework adds about 36.83MiB before compression; the final IPA size is measured
by the cloud job, not inferred from the 222MiB download.
