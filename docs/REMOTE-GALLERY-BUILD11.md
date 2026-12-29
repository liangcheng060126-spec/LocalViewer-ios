# LocalViewer Reader 1.1.4 (11)

Implementation contract: `E:/GPT/LocalViewer-ios-remote-gallery-spec-63a.md`.
Worktree: `E:/GPT/LocalViewer-ios-custom`, branch `ios-custom`.
Android reference package: `LocalViewer-public-1.14.17.1`; iOS reading-rules
version remains `1.14.28.1`. Android is read-only; only its original icon was read.
No ADB command, push, cloud build or device installation is part of this delivery.

## Behavior and ownership

Opening a remote image builds the complete image list for its container, sorts
once and locates the selected stable entry ID. `005.jpg` in `001` through `008`
starts at index 4, with fraction zero. The folder menu's **Open as Gallery** uses
authorized progress; a subsequent explicit image click overrides that progress.
Search in WebDAV/SMB re-lists the actual parent without the search filter. Service
searches without a reconstructible parent explicitly open the complete current
results as an ephemeral session. Listing completion counts raw records and
batches, including pages fetched manually: at most 20,000 records / 200 batches,
with repeated cursors, nonterminal empty batches and stale source epochs rejected.

Image reading bypasses TransferCenter, LibraryStore imports and network library
links. The context-menu download remains an explicit transfer/import operation.
Directory navigation, audio/video playback, document opening, the music mini
player and actual-URL Quick Look previews retain their own inputs. Galleries
never participate in ComicSeries chapter navigation.

Files image clicks use the complete indexed model to find visible, nontrashed,
direct siblings from the same authorized source. Folder sorting and favorites
apply before exact selected-ID lookup. Archive members, Photos and imported
copies keep their existing entrances. An explicit ImagePageSource list owns one
FilesLease, resolves and checks each file on the render queue and does not decode
page zero during initialization. A direct Files folder reuses the sibling-gallery
path only when its full image set equals the direct set; otherwise recursive
folder reading remains separate. Exact-set folders can fall back to legacy
directory progress without writing that progress into a single-image Book.

## Loading, cancellation and budgets

`GalleryRequests` is the production scheduler exercised by controllable Core
tests. It installs subscriptions before launching work, merges same-key readers,
promotes priorities, and keeps physical slots occupied until cancelled reads
actually unwind. Cancelling one subscriber preserves the other subscribers;
completion IDs prevent an old request from deleting a replacement. Priority is
visible page, current-page action, neighboring prefetch, then thumbnail. Global
network concurrency is three; per-source concurrency is at most two, SMB uses
one, and background work occupies at most one slot. Visible work can preempt
pure background demand. The canvas limits prefetch to two neighboring spreads,
cancels work leaving the window, and releases cells when they leave the screen.

HTTP uses the existing authenticated transport and bounded full GET. SMB checks
stat, validator and positive length, reads in 1 MiB chunks and verifies the final
stat. Original images are capped at 64 MiB each. Originals use the independent
`Caches/RemoteGallery` cache, a 256 MiB / 256-file LRU with reservations. The
cache actor returns immutable byte snapshots so disk eviction cannot invalidate
an active decoder. A bounded 128 MiB session byte buffer supports active reading
and is released on close or memory pressure. Orphans from the previous launch
are removed; cache metadata is deliberately not treated as a durable grant.
Versionless images and denied-history sessions never gain cross-session reuse.

Only ready immutable bytes enter the serial GalleryDecoder; no OperationQueue
waits synchronously on a Task. ImageIO downsamples with orientation correction,
an 8192-pixel edge limit and 24-million output-pixel limit. The decoded cache
uses a 96 MiB cost target. Real aspect ratios are stored by page ID, reapplied on
rotation/sort, and update the wide-cover grouping only when grouping changes.
Continuous layout updates are coalesced and deferred while the user drags.
Explicit focus is retained in a dual spread, including its RTL second page.
Autoplay/slideshow wait for the current page to decode. Failed pages can retry;
late lower-quality results and failed magnification do not erase a good image.

Remote covers receive full entries. They debounce for 150 ms and reuse a shared
loader. Network thumbnail bodies have a hard 2 MiB cap, including unknown-length
HTTP responses; known oversized originals stay placeholders unless a verified
original is already available locally. ImageIO produces orientation-correct,
first-frame thumbnails at 320 pixels. Thumbnail memory is costed at 16 MiB;
only re-encoded small images enter the independent 32 MiB / 512-file disk LRU.
Privacy/source epochs guard requests, cache hits, publication and display.
`serverArtwork=false` suppresses automatic artwork requests and display;
`coverCache=false` allows visible-row rendering without cache reuse or writes.
Storage settings clear both new caches and revoke pending writes.

Plex photos require a real Part key in JSON or XML. Fin photos without an
implemented original-image endpoint are read-disabled files, never fabricated
video/image URLs. OPDS uses its acquisition endpoint. Existing transport
authentication scope, redirects, downgrade prevention and temporary sessions
remain authoritative.

## History, privacy, backups and diagnostics

Stable resource keys use `gallery:v1:<protocol>:<relative-directory>` and the
real source UUID. Root paths have an empty suffix. Strict parsing rejects unknown
versions/protocols, imported-source IDs, URLs, control characters, traversal,
queries, fragments and oversized keys. Temporary service containers remain
memory-only. Book UUIDs and `img-v1-` page anchors derive from SHA-256, never
Swift hashValue. HUD sorting preserves current page identity; permitted sorting
preferences retain the existing UUID-keyed format.

MediaIndex owns gallery sessions and commit sequences. It atomically deduplicates
progress and nondirectory history, preserves the 50,000-entry limit and rechecks
the synchronous HistoryAuthorization generation and persisted policy at commit.
Only successfully displayed current-page snapshots are eligible; debounce is one
second, with background/exit flush. History clear, source invalidation, restore
freeze and session close revoke old writes. Disabling then reenabling a policy
cannot revive an old callback. Legacy didRead/saveProgress cannot double-write
gallery records. History synthesizes read-only gallery rows from validated keys
and existing sources without injecting synthetic library or playback records.
Unfulfillable favorite/export/delete selection actions are disabled for those rows.

Backup schema remains 1, with separate history and progress selections, strict
existing path/credential checks, bounded chapter anchors and Int32 page bounds.
Old backups without page anchors fall back to their clamped numeric page.
Remote failure events use the existing typed diagnostics and response/decode/
storage phases; the 80-event ring, 14-field event whitelist and nine-field offline
report stay unchanged. No page ID, path, filename, source UUID, endpoint,
credential, EXIF or exception text is added to diagnostic events.

## Icon and toolchain

The original 512-square opaque RGBA source was converted to RGB and resized
without cropping, masks or extra borders using Lanczos:

- Source file SHA-256: `717be8faa7a17584511b6ae66bb4620f729b35a1166fd61cc599c0648c91fc4b`.
- Target RGB pixel SHA-256: `9fb40b7849344c19aabb48fa0d72b97b0a4ecf2d255cf3a39abaef277a8818d3`.
- Target IHDR: `(1024, 1024, 8, 2, 0, 0, 0)`; no `tRNS`; all chunk CRCs valid;
  complete IEND; 3,146,752 inflated scanline bytes. The Python preflight now also
  reconstructs PNG filters and checks the exact RGB pixel digest without Pillow.
- `generate-assets.py` generates the existing offline probe fixtures and preserves
  the icon. Pillow is only a local conversion tool, never a CI dependency.

iOS 16.0, Swift 5.0, minimal concurrency checking, application-target Swift/C
warnings-as-errors, Xcode 16.4 and the three locked xcodebuild-list flags remain.
ReaderCore has no new package dependency. Package.resolved and
PlaybackVendor.json remain byte-for-byte unchanged.

## Local evidence and remaining acceptance

Final command results are recorded in `remote-gallery-build11-validation.txt`;
the complete WSL XCTest output is `remote-gallery-build11-core-tests.txt`.
The original 443 XCTest methods remain. The two new files add 58 methods,
covering ordering/selection, listing/layout, real scheduler cancellation/budgets,
and authorization/backup/diagnostic boundaries.

Windows/WSL verification is separate from Apple SDK and device acceptance.
Codemagic must still run all macOS XCTest cases and Xcode 16.4 Release against
the real iPhoneOS SDK. In particular inspect actor isolation/Sendable diagnostics,
UIKit/ImageIO SDK types, bounded HTTP behavior, AMSMB2 cancellation, imported
asset compilation, both language bundles, pinned framework audit and the final
arm64 IOS Mach-O / unsigned package checks. Expected output is
`LocalViewerReader-1.1.4-11-ios-arm64-unsigned.ipa`, SHA256SUMS.txt and
embedded-frameworks.json.

All physical-device checks remain **pending**: separately record WebDAV, SMB,
Files roots/subfolders and available OPDS/Plex image catalogs; the eight-image
5/8 and subsequent 2/8 case; folder/history resume; list/grid covers; transfer,
import and network-link count deltas of zero; network byte counts and memory;
rapid scrubbing, source/account changes, offline/auth/404/oversize/corrupt retry;
dual-page/RTL/EXIF/rotation/webtoon/gestures; current-page metadata, copy/share/
PNG/JPEG; Files revocation; all privacy toggles, cache/history clearing and backup
restore. Upgrade from build 10 must also confirm the black icon and both
diagnostic versions, followed by imported-book/archive/PDF/text/EPUB/audio/video
regression. No local parser or Core test is reported as iPhone acceptance.
