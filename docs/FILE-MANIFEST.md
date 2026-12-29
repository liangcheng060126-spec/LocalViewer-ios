# Source file manifest - 1.1.4 (11)

Current version: 1.1.4 (11). 145 implementation Swift files (61 Core, 84 App), 24 XCTest source files, plus Package.swift. Generated projects, vendor binaries and build caches are excluded. Build 11 adds GalleryRules, GalleryRequests, GalleryCacheRules, GalleryHistoryPermit, ReaderInput, RemoteImagePageSource, RemoteGalleryCatalog, RemoteGalleryLoader, RemoteThumbnailLoader and two gallery XCTest files. Current local validation and remaining Apple SDK / device checks are recorded in REMOTE-GALLERY-BUILD11.md. The tables below retain their original milestone responsibilities.

| Build 7 addition | Responsibility |
|---|---|
| `App/Theme/LVDesignSystem.swift` | Complete SwiftUI theme adapter, dimensions, search/title bars, phone/rail navigation, cards, empty states, add-source sheet and bundle version display |
| `Core/ThemeSurfaceRules.swift` | Platform independent visual role resolver reusing the existing palette, Oklab and contrast algorithms; exact Android and screenshot-baseline colors |
| `Tests/ReaderCoreTests/UIUnificationTests.swift` | 17 tests for exact color roles, all 69 palettes, overrides, saved theme compatibility, search authorization, app-lock redraw and version/whitelist |
| `docs/UI-UNIFICATION-BUILD7.md` | Scope, UI decisions, dimensions/colors, page coverage and local/cloud/device validation boundaries |
| `docs/ui-build7-*.txt` | Actual Swift test, Swift syntax, Python preflight and Bash syntax outputs |

| File | Responsibility |
|---|---|
| `.gitattributes` | Project metadata, build configuration, application entry, license or documentation |
| `.github/workflows/ios-unsigned-ipa.yml` | Project metadata, build configuration, application entry, license or documentation |
| `.gitignore` | Project metadata, build configuration, application entry, license or documentation |
| `App/AppModel.swift` | MainActor local/remote library/resource presentation, validated resolution and shared network workspace |
| `App/Backup/BackupService.swift` | Coherent frozen snapshot/export and explicit optional Keychain credential capture |
| `App/Backup/BackupSettings.swift` | Real backup settings, secure password fields, system Files importer/exporter and file association |
| `App/Backup/RestorePreview.swift` | Validated per-partition summary, merge/replace choice, selection and explicit confirmation |
| `App/Backup/RestoreService.swift` | Confirmed restore integration, quiescence/freeze, Keychain transaction and startup recovery |
| `App/Browse/ArchiveBrowser.swift` | Read-only ZIP/TAR virtual directories and member previews |
| `App/Browse/BrowseHome.swift` | Storage/sources/folders, directory history and explorer windows panel |
| `App/Browse/FileActions.swift` | Coordinated export snapshots, system sharing/Files save and Quick Look |
| `App/Browse/FilesAccess.swift` | Balanced security-scope leases, bookmarks and read-only local scanning |
| `App/History/HistoryView.swift` | Category/default filtering, directory area, search and history cleanup |
| `App/Library/DocumentPicker.swift` | Native library import, cover, picker or trash adapter |
| `App/Library/LibraryHome.swift` | Library categories, shelf aggregation and series detail |
| `App/Library/LibraryStore.swift` | Existing durable import/trash journal plus media imports and history policy |
| `App/Library/LibraryView.swift` | Compatibility entry forwarding to the four-stack shell |
| `App/Library/MediaGrid.swift` | Shared covers, grid/list, search, sorting, selection and export bar |
| `App/Library/ThumbnailService.swift` | Native library import, cover, picker or trash adapter |
| `App/Library/TrashView.swift` | Native library import, cover, picker or trash adapter |
| `App/LocalViewerReaderApp.swift` | Project metadata, build configuration, application entry, license or documentation |
| `App/Music/MusicArtwork.swift` | Bounded embedded/local/server covers and album/artist metadata cache |
| `App/Music/MusicLibrary.swift` | Real song/album/artist/favorite/playlist browsing and sorting |
| `App/Music/MusicMiniPlayer.swift` | Shared-session floating/docked controls and reader-safe gesture placement |
| `App/Music/MusicPlayerView.swift` | Music player, output route, favorites, timer and editable queue |
| `App/Music/MusicPlaylists.swift` | App-private saved playlist persistence and UI error state |
| `App/Network/HTTPTransport.swift` | Ephemeral streaming URLSession, Basic/Digest challenges, bounded responses and safe redirect delegate |
| `App/Network/LocalServerDiscovery.swift` | User-triggered SMB Bonjour browsing and bounded Network.framework resolution |
| `App/Network/MediaServerProviders.swift` | Plex/Fin/Subsonic endpoints, login/discovery, stable identity and catalog/cover/stream mapping |
| `App/Network/PlaybackHTTPBridge.swift` | Loopback-only, session-token streaming with bounded Range/HLS forwarding |
| `App/Network/RemoteCache.swift` | Per-source/revision bounded cache, validators, active reservations and eviction |
| `App/Network/RemoteCatalogView.swift` | Live directory navigation, search/pagination/covers, transfers and capability-gated remote actions |
| `App/Network/RemoteProvider.swift` | Actor provider contract plus real WebDAV/HTTP source operations, Range and stream resources |
| `App/Network/SMBProvider.swift` | AMSMB2 4.0.3 per-share actor, encryption, capability probe, chunks, writes and reconnect |
| `App/Playback/AVPlayerEngine.swift` | Native AVQueuePlayer/layer, tracks/chapters, HDR/SDR and observation cleanup |
| `App/Playback/MediaSession.swift` | Session queue, engine lifecycle/fallback, bounded retry, subtitle leases, resume and sleep timer |
| `App/Playback/NowPlayingService.swift` | Lock-screen/control-center metadata, artwork and remote commands |
| `App/Playback/PlaybackControls.swift` | Shared progress, status, rate and real engine controls |
| `App/Playback/PlaybackCoordinator.swift` | Music/video focus, all source resolution, history privacy, audio session and entry-point coordination |
| `App/Playback/PlaybackEngine.swift` | Actual engine contract, resource lifetime and redacted failure mapping |
| `App/Playback/PlaybackResourceLoader.swift` | Cancellable AVAsset byte-range loading via existing remote providers |
| `App/Playback/VLCKitEngine.swift` | Official MobileVLCKit software playback, drawable, tracks, ASS and chapters |
| `App/Reader/AutoTurnDriver.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/ContentsView.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/EPUBPageSource.swift` | EPUB text/image paths and TAR image rendering adapters |
| `App/Reader/ImagePageSource.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/PDFPageSource.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/ReaderCanvas.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/ReaderGestures.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/ReaderHUD.swift` | Display/brightness/idle-timer settings and thumbnail jump grid |
| `App/Reader/ReaderMetadata.swift` | ImageIO metadata and bounded lazy cover loader |
| `App/Reader/ReaderScreen.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/ReaderSession.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/SpeedPanel.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/TextPageSource.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Reader/TextPaginator.swift` | Native reader canvas, gestures, layout, rendering or lifecycle adapter |
| `App/Settings/DiagnosticsService.swift` | Reader preferences/settings or offline diagnostic UI |
| `App/Settings/DiagnosticsView.swift` | Reader preferences/settings or offline diagnostic UI |
| `App/Settings/LocalSettings.swift` | Android-aligned General/Sources/Privacy/Downloads/Advanced/About pages |
| `App/Settings/PlaybackPreferences.swift` | Independent video/music defaults, legacy tone-map value and local reset |
| `App/Settings/PlaybackSettings.swift` | Wired video/music playback, gesture, background, timer and reset settings |
| `App/Settings/PrivacyController.swift` | Independent scene window privacy mask and device authentication lock with delay |
| `App/Settings/ReaderPreferences.swift` | Reader preferences/settings or offline diagnostic UI |
| `App/Settings/SettingsView.swift` | Reader preferences/settings or offline diagnostic UI |
| `App/Shell/AppRouter.swift` | Independent Codable navigation stacks, windows and scroll restoration |
| `App/Shell/AppShell.swift` | Four tabs, adaptive rail, explorer overlay and fullscreen presentation |
| `App/Sources/CredentialStore.swift` | Device-only per-source/per-field Security.framework Keychain credentials and secure queue storage |
| `App/Sources/NetworkWorkspace.swift` | Persisted source transactions, provider invalidation, approved alternates and local-library links |
| `App/Sources/SourceManager.swift` | Real source add/edit/test/delete, explicit HTTP/writes, Plex PIN and server/SMB discovery UI |
| `App/Theme/ThemeStore.swift` | Persistent live theme, UIKit/system colors and bilingual 69-palette picker |
| `App/Transfers/RemoteTrash.swift` | Durable WebDAV MOVE intents, ambiguous-result reconciliation, restore and confirmed delete |
| `App/Transfers/SecureTransferJournal.swift` | Credential-bearing transfer descriptors for Keychain-only persistence and paused relaunch recovery |
| `App/Transfers/TransferCenter.swift` | Unified bounded downloads/uploads, cancel/pause/retry, safe recovery and automatic library import |
| `App/Transfers/TransferPanel.swift` | Live queue status/progress and real pause/resume/cancel/retry/open controls |
| `App/Video/VideoGestures.swift` | Native single/double/two-finger/pan/hold/pinch gestures and system volume |
| `App/Video/VideoPlayerController.swift` | System PiP lifetime, actual capability, restore, rotation and HUD timing |
| `App/Video/VideoPlayerView.swift` | Full-screen video surface, HUD, captions, track/episode/chapter controls |
| `Config/Info.plist` | Project metadata, build configuration, application entry, license or documentation |
| `Config/Package.resolved` | Exact AMSMB2 and test-only swift-atomics source pins |
| `Config/PlaybackVendor.json` | Official archive and original arm64 binary hash, platform, SDK and install-name pins |
| `Core/AutoTurnMachine.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/AutomaticHistoryPersistence.swift` | History-authorized navigation and playback tag persistence with originating request generations |
| `Core/BackupArchive.swift` | Versioned portable partitions, selected projection, bounded chunk container and authenticated terminal |
| `Core/BackupCrypto.swift` | Apple CryptoKit/CommonCrypto and Linux system OpenSSL AES-256-GCM/PBKDF2 adapter |
| `Core/BackupPreferences.swift` | Typed owned preference whitelist, capture/validation/apply without credentials or paths |
| `Core/BackupValidation.swift` | Strict archive shape, UUID/path/enum/length/progress/partition/capability validation |
| `Core/BrowserRules.swift` | Natural sorting, per-folder options, history/search and multi-selection policy |
| `Core/CatalogSnapshot.swift` | Versioned catalog validation, progress normalization and bookmark state rules |
| `Core/ChapterParser.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ComicInfoParser.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ComicSeries.swift` | Series aggregation, natural chapter order, resume and slideshow rules |
| `Core/DiagnosticReport.swift` | 1.1.0 (4) fixed-field report, offline playback rules and explicitly untested device playback |
| `Core/EPUBParser.swift` | Bounded container/OPF/spine/NAV/NCX parsing and manifest validation |
| `Core/EbookMarkup.swift` | Safe paragraph/emphasis/image/anchor extraction and lightweight Markdown |
| `Core/HTTPRangeRules.swift` | Int64 ranges, 206/Content-Range/version checks and Digest challenge grammar |
| `Core/LibraryJournal.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/LibraryModels.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/MediaIndex.swift` | Moved from App: actual actor-serialized catalog and durable privacy commit gates, tested directly |
| `Core/MediaModels.swift` | Unified source/resource/media identity and Stage 1 migration |
| `Core/MigrationRules.swift` | Stage 1 index/progress migration, originals preservation, cleared-history marker and idempotence |
| `Core/MilestoneProbes.swift` | Real offline EPUB/ComicInfo/theme/protocol/CUE/SRT/crypto/migration probes |
| `Core/MusicQueueRules.swift` | Validated queue, shuffle/repeat, reordering and monotonic sleep timer |
| `Core/NetworkPolicy.swift` | Source validation, explicit HTTP policy, auth scope/redirect stripping and bound alternate approval |
| `Core/OPDSParser.swift` | OPDS Atom/JSON/groups, acquisition/cover/MIME links and safe OpenSearch templates |
| `Core/PaletteCatalog.swift` | 69 original numbered Android palette values with source checksum |
| `Core/PersistentState.swift` | Shared bounded validated state readers/writers, exclusive restore lease and transaction-bound rollback key lifecycle |
| `Core/PlaybackHTTPRules.swift` | Closed/open/suffix HTTP ranges and forwarding grammar |
| `Core/PlaybackModels.swift` | Engine routing, bounded resume/completion, stable playback entries and privacy rules |
| `Core/PlaybackRetry.swift` | Pure monotonic 180-second / 3-second retry state machine |
| `Core/PlaylistParser.swift` | Bounded CUE/M3U/M3U8/PLS parsing, 75fps cue timelines and path safety |
| `Core/PrivacyLockMachine.swift` | Persistent app-lock state and stale authentication callback protection independent of the snapshot cover |
| `Core/PrivacyPolicy.swift` | Privacy policy plus synchronized last-moment history/search/queue/cache authorization |
| `Core/ProbeFixtures.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ProbeLatch.swift` | Sendable, lock-protected, single-resume diagnostic continuation |
| `Core/ReaderModeProgressStore.swift` | Durable independent EPUB mode anchors and safe migration out of UserDefaults |
| `Core/ReaderRules.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/RemoteModels.swift` | Shared remote catalog/stat/playback resources, MIME filenames and write-capability rules |
| `Core/RemotePlaybackIndex.swift` | Moved from App: stable credential-free remote playback descriptors, portable backup validation |
| `Core/RestorePlan.swift` | Pure merge/replace planning, conflict validation and restore preview counts |
| `Core/RestoreTransaction.swift` | Encrypted pre-restore byte snapshot, fixed file allowlist, atomic writes and crash rollback |
| `Core/SafeXML.swift` | No-DTD XML tree with byte/depth/node limits and safe container paths |
| `Core/ServerCatalogParser.swift` | Plex XML/JSON, Emby/Jellyfin Items and Navidrome/Subsonic catalog mapping |
| `Core/SpreadLayout.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/SubtitleParser.swift` | Encoding-aware SRT/VTT/ASS/SSA timed text, offsets and seeking |
| `Core/TARReader.swift` | Bounded standard TAR header/checksum/path/member reader |
| `Core/TextAppearance.swift` | UI-free text layout parameters and margin bounds |
| `Core/TextDecoder.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/TextNavigation.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ThemeRules.swift` | Color roles, Oklab tonal levels, contrast, Solarized and AMOLED precedence |
| `Core/TransferRules.swift` | Transfer lifecycle, relaunch policy, concurrency, confirmation limits and scoped upload staging |
| `Core/VideoGestureRules.swift` | Video gestures, episode preference, mini-player placement and playback focus rules |
| `Core/WebDAVParser.swift` | SafeXML multistatus/propstat/href parsing, namespaces, partial failure and DAV privilege downgrade |
| `Core/ZIPReader.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `LICENSE` | Project metadata, build configuration, application entry, license or documentation |
| `NOTICE` | Project metadata, build configuration, application entry, license or documentation |
| `Package.swift` | Project metadata, build configuration, application entry, license or documentation |
| `README.md` | Project metadata, build configuration, application entry, license or documentation |
| `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | App resource, image asset or required-reason privacy declaration |
| `Resources/Assets.xcassets/AppIcon.appiconset/Contents.json` | App resource, image asset or required-reason privacy declaration |
| `Resources/Assets.xcassets/Contents.json` | App resource, image asset or required-reason privacy declaration |
| `Resources/MobileVLCKit-COPYING.txt` | Official MobileVLCKit LGPL text bundled for in-app reading |
| `Resources/PrivacyInfo.xcprivacy` | App resource, image asset or required-reason privacy declaration |
| `Resources/THIRD-PARTY-PLAYBACK.txt` | Bundled vendor source/provenance/license notice |
| `Resources/ThirdParty/AMSMB2-LICENSE.txt` | Unmodified combined upstream LGPL-2.1 license |
| `Resources/ThirdParty/THIRD-PARTY-NOTICES.txt` | Bundled source/version/license provenance notice |
| `Resources/ThirdParty/libsmb2-COPYING.txt` | Unmodified libsmb2 library/example license scope notice |
| `Resources/en.lproj/InfoPlist.strings` | English local-network permission purpose |
| `Resources/en.lproj/Localizable.strings` | 473 bilingual UI/diagnostic keys; exact five auto-turn labels retained |
| `Resources/zh-Hans.lproj/InfoPlist.strings` | Simplified Chinese local-network permission purpose |
| `Resources/zh-Hans.lproj/Localizable.strings` | 473 bilingual UI/diagnostic keys; exact five auto-turn labels retained |
| `Support/CBackupCrypto/CBackupCrypto.c` | Linux-only system OpenSSL EVP/PBKDF2 bridge; excluded from production iOS source target |
| `Support/CBackupCrypto/include/CBackupCrypto.h` | Small C declarations for system crypto interoperability in Linux tests |
| `THIRD-PARTY-NOTICES.md` | Pinned upstream source, combined license and dynamic-link provenance |
| `Tests/ReaderCoreTests/ArchiveTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/BackupTests.swift` | Encrypted/plain roundtrips, known answers, corrupt input, partition plans and fault/crash recovery |
| `Tests/ReaderCoreTests/DiagnosticsConcurrencyTests.swift` | Actual ProbeLatch completion/timeout race regressions |
| `Tests/ReaderCoreTests/DocumentTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/EPUBTests.swift` | EPUB parsing, security, cancellation and multi-entry ZIP fixtures |
| `Tests/ReaderCoreTests/FinalAuditRegressionTests.swift` | 57 final audit business regressions for lock, backup, media repair, privacy, restore safety, partitions and cold migration |
| `Tests/ReaderCoreTests/Fixtures/README.md` | Actual Stage 1 encoder output / provenance from a9a257de20; synthetic content, migration resource |
| `Tests/ReaderCoreTests/Fixtures/stage1-library.json` | Actual Stage 1 encoder output / provenance from a9a257de20; synthetic content, migration resource |
| `Tests/ReaderCoreTests/Fixtures/stage1-progress.json` | Actual Stage 1 encoder output / provenance from a9a257de20; synthetic content, migration resource |
| `Tests/ReaderCoreTests/GestureTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/HistoryCommitTests.swift` | Real MediaIndex disk-write tests across every source/media category and freeze/reload |
| `Tests/ReaderCoreTests/LibraryIndexTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/MigrationPrivacyTests.swift` | Exact Stage 1 serialized shape, legacy markers/defaults and full privacy/diagnostic rules |
| `Tests/ReaderCoreTests/MilestoneModelTests.swift` | Browse/history/selection/theme/series/migration/slideshow regressions |
| `Tests/ReaderCoreTests/NetworkParserTests.swift` | 24 protocol/XML/JSON/OpenSearch/MIME/privilege XCTest methods |
| `Tests/ReaderCoreTests/NetworkPolicyTests.swift` | 26 network policy/auth/approval/capability XCTest methods |
| `Tests/ReaderCoreTests/PlaybackTests.swift` | 81 new routing/retry/HTTP/gesture/playlist/subtitle/queue/privacy/focus/timer tests |
| `Tests/ReaderCoreTests/PrivacyTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/ReaderModeProgressTests.swift` | EPUB anchor migration, failure preservation and progress-only restore |
| `Tests/ReaderCoreTests/ReaderRulesTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/TARTests.swift` | TAR data, timestamps, paths, links, CRC header and duplicate regressions |
| `Tests/ReaderCoreTests/TransferAndRangeTests.swift` | 19 range/queue/relaunch/cancel/concurrency/staging XCTest methods |
| `codemagic.yaml` | Project metadata, build configuration, application entry, license or documentation |
| `docs/ANDROID-PARITY.md` | Complete M1–M4 Android 1.14.28.1 comparison separating implemented/built/device/platform gaps |
| `docs/FILE-MANIFEST.md` | Retained design/audit/verification documentation |
| `docs/M4-FINAL-AUDIT-FIXES.md` | Complete P0/P1/P2 and required regression traceability with explicit device acceptance limits |
| `docs/MILESTONE-1.md` | M1 implementation, contracts, limits and pending cloud/device acceptance |
| `docs/MILESTONE-2.md` | M2 implementation, dependency decisions, verification and explicit cloud/device boundaries |
| `docs/MILESTONE-3.md` | M3 implementation, actual local verification, vendor facts and pending acceptance boundaries |
| `docs/MILESTONE-4.md` | M4 implementation, exact backup format, transaction semantics and honest verification limits |
| `docs/VALIDATION.md` | Retained design/audit/verification documentation |
| `docs/m1-windows-verification.txt` | Actual M1 Windows verifier, Bash and grammar-check outputs |
| `docs/m2-swift-test.txt` | Actual Swift 6.1.2 Linux warnings-as-errors compile/XCTest execution output; three platform skips |
| `docs/m2-windows-verification.txt` | Actual Python/-S/Shell/source audit and grammar verification output |
| `docs/m4-bash-syntax.txt` | Actual M4 verification output; no device/user content |
| `docs/m4-final-fix-bash-syntax.txt` | Final build-6 verification output |
| `docs/m4-final-fix-swift-syntax.txt` | Final build-6 verification output |
| `docs/m4-final-fix-swift-test.txt` | Final build-6 verification output |
| `docs/m4-final-fix-windows-verification.txt` | Final build-6 verification output |
| `docs/m4-swift-syntax.txt` | Actual M4 verification output; no device/user content |
| `docs/m4-swift-test.txt` | Actual M4 verification output; no device/user content |
| `docs/m4-windows-verification.txt` | Actual M4 verification output; no device/user content |
| `docs/windows-verification.txt` | Retained design/audit/verification documentation |
| `project.yml` | Project metadata, build configuration, application entry, license or documentation |
| `scripts/audit-embedded-frameworks.py` | Audit embedded arm64/iPhoneOS dylibs, rpaths, minimum OS, signatures and binary SHA-256 |
| `scripts/build-unsigned-ipa.sh` | Reproducible build, generation or verification script |
| `scripts/generate-assets.py` | Reproducible build, generation or verification script |
| `scripts/install-xcodegen.sh` | Reproducible build, generation or verification script |
| `scripts/prepare-vlc.py` | Full official archive verification and exact arm64 framework preparation before XcodeGen |
| `scripts/test-core.sh` | Portable warnings-as-errors Swift Core test entry for macOS or Linux |
| `scripts/verify-ios.py` | Reproducible build, generation or verification script |
| `scripts/verify-ipa-permissions.py` | Inspect actual IPA base and binary localized Face ID / local-network declarations |
| `scripts/verify-smb-package.py` | Validate actual fetched AMSMB2/libsmb2 commits, product manifests and SwiftPM lock pins |
| `scripts/vlc_binary.py` | Shared stdlib fat/thin Mach-O parser and iPhoneOS dylib audit |
