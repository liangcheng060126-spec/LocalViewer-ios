# Complete M2 source file manifest

132 tracked source/configuration/resource/documentation files, including 95 Swift files (31 Core, 51 App, 13 test files). Generated projects, build caches, cloned source audits and temporary compiler shims are excluded. Current version: 1.1.0 (3). Validation boundaries: MILESTONE-2.md.

| File | Responsibility |
|---|---|
| `.gitattributes` | Project metadata, build configuration, application entry, license or documentation |
| `.github/workflows/ios-unsigned-ipa.yml` | Project metadata, build configuration, application entry, license or documentation |
| `.gitignore` | Project metadata, build configuration, application entry, license or documentation |
| `App/AppModel.swift` | MainActor local/remote library/resource presentation, validated resolution and shared network workspace |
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
| `App/Library/MediaIndex.swift` | Actor-serialized atomic catalog, favorites/history/progress/folder settings |
| `App/Library/ThumbnailService.swift` | Native library import, cover, picker or trash adapter |
| `App/Library/TrashView.swift` | Native library import, cover, picker or trash adapter |
| `App/LocalViewerReaderApp.swift` | Project metadata, build configuration, application entry, license or documentation |
| `App/Network/HTTPTransport.swift` | Ephemeral streaming URLSession, Basic/Digest challenges, bounded responses and safe redirect delegate |
| `App/Network/LocalServerDiscovery.swift` | User-triggered SMB Bonjour browsing and bounded Network.framework resolution |
| `App/Network/MediaServerProviders.swift` | Plex/Fin/Subsonic endpoints, login/discovery, stable identity and catalog/cover/stream mapping |
| `App/Network/RemoteCache.swift` | Per-source/revision bounded cache, validators, active reservations and eviction |
| `App/Network/RemoteCatalogView.swift` | Live directory navigation, search/pagination/covers, transfers and capability-gated remote actions |
| `App/Network/RemoteProvider.swift` | Actor provider contract plus real WebDAV/HTTP source operations, Range and stream resources |
| `App/Network/SMBProvider.swift` | AMSMB2 4.0.3 per-share actor, encryption, capability probe, chunks, writes and reconnect |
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
| `Config/Info.plist` | Project metadata, build configuration, application entry, license or documentation |
| `Config/Package.resolved` | Exact AMSMB2 and test-only swift-atomics source pins |
| `Core/AutoTurnMachine.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/BrowserRules.swift` | Natural sorting, per-folder options, history/search and multi-selection policy |
| `Core/CatalogSnapshot.swift` | Versioned catalog validation, progress normalization and bookmark state rules |
| `Core/ChapterParser.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ComicInfoParser.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ComicSeries.swift` | Series aggregation, natural chapter order, resume and slideshow rules |
| `Core/DiagnosticReport.swift` | 1.1.0 (3) fixed-field report, offline network probes and explicitly untested SMB interoperability |
| `Core/EPUBParser.swift` | Bounded container/OPF/spine/NAV/NCX parsing and manifest validation |
| `Core/EbookMarkup.swift` | Safe paragraph/emphasis/image/anchor extraction and lightweight Markdown |
| `Core/HTTPRangeRules.swift` | Int64 ranges, 206/Content-Range/version checks and Digest challenge grammar |
| `Core/LibraryJournal.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/LibraryModels.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/MediaModels.swift` | Unified source/resource/media identity and Stage 1 migration |
| `Core/NetworkPolicy.swift` | Source validation, explicit HTTP policy, auth scope/redirect stripping and bound alternate approval |
| `Core/OPDSParser.swift` | OPDS Atom/JSON/groups, acquisition/cover/MIME links and safe OpenSearch templates |
| `Core/PaletteCatalog.swift` | 69 original numbered Android palette values with source checksum |
| `Core/ProbeFixtures.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ProbeLatch.swift` | Sendable, lock-protected, single-resume diagnostic continuation |
| `Core/ReaderRules.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/RemoteModels.swift` | Shared remote catalog/stat/playback resources, MIME filenames and write-capability rules |
| `Core/SafeXML.swift` | No-DTD XML tree with byte/depth/node limits and safe container paths |
| `Core/ServerCatalogParser.swift` | Plex XML/JSON, Emby/Jellyfin Items and Navidrome/Subsonic catalog mapping |
| `Core/SpreadLayout.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/TARReader.swift` | Bounded standard TAR header/checksum/path/member reader |
| `Core/TextAppearance.swift` | UI-free text layout parameters and margin bounds |
| `Core/TextDecoder.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/TextNavigation.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `Core/ThemeRules.swift` | Color roles, Oklab tonal levels, contrast, Solarized and AMOLED precedence |
| `Core/TransferRules.swift` | Transfer lifecycle, relaunch policy, concurrency, confirmation limits and scoped upload staging |
| `Core/WebDAVParser.swift` | SafeXML multistatus/propstat/href parsing, namespaces, partial failure and DAV privilege downgrade |
| `Core/ZIPReader.swift` | Retained Foundation reader rules, parsers, models and diagnostics |
| `LICENSE` | Project metadata, build configuration, application entry, license or documentation |
| `NOTICE` | Project metadata, build configuration, application entry, license or documentation |
| `Package.swift` | Project metadata, build configuration, application entry, license or documentation |
| `README.md` | Project metadata, build configuration, application entry, license or documentation |
| `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` | App resource, image asset or required-reason privacy declaration |
| `Resources/Assets.xcassets/AppIcon.appiconset/Contents.json` | App resource, image asset or required-reason privacy declaration |
| `Resources/Assets.xcassets/Contents.json` | App resource, image asset or required-reason privacy declaration |
| `Resources/PrivacyInfo.xcprivacy` | App resource, image asset or required-reason privacy declaration |
| `Resources/ThirdParty/AMSMB2-LICENSE.txt` | Unmodified combined upstream LGPL-2.1 license |
| `Resources/ThirdParty/THIRD-PARTY-NOTICES.txt` | Bundled source/version/license provenance notice |
| `Resources/ThirdParty/libsmb2-COPYING.txt` | Unmodified libsmb2 library/example license scope notice |
| `Resources/en.lproj/InfoPlist.strings` | English local-network permission purpose |
| `Resources/en.lproj/Localizable.strings` | 473 bilingual UI/diagnostic keys; exact five auto-turn labels retained |
| `Resources/zh-Hans.lproj/InfoPlist.strings` | Simplified Chinese local-network permission purpose |
| `Resources/zh-Hans.lproj/Localizable.strings` | 473 bilingual UI/diagnostic keys; exact five auto-turn labels retained |
| `THIRD-PARTY-NOTICES.md` | Pinned upstream source, combined license and dynamic-link provenance |
| `Tests/ReaderCoreTests/ArchiveTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/DiagnosticsConcurrencyTests.swift` | Actual ProbeLatch completion/timeout race regressions |
| `Tests/ReaderCoreTests/DocumentTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/EPUBTests.swift` | EPUB parsing, security, cancellation and multi-entry ZIP fixtures |
| `Tests/ReaderCoreTests/GestureTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/LibraryIndexTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/MilestoneModelTests.swift` | Browse/history/selection/theme/series/migration/slideshow regressions |
| `Tests/ReaderCoreTests/NetworkParserTests.swift` | 24 protocol/XML/JSON/OpenSearch/MIME/privilege XCTest methods |
| `Tests/ReaderCoreTests/NetworkPolicyTests.swift` | 26 network policy/auth/approval/capability XCTest methods |
| `Tests/ReaderCoreTests/PrivacyTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/ReaderRulesTests.swift` | Retained Stage 1 ReaderCore XCTest regressions |
| `Tests/ReaderCoreTests/TARTests.swift` | TAR data, timestamps, paths, links, CRC header and duplicate regressions |
| `Tests/ReaderCoreTests/TransferAndRangeTests.swift` | 19 range/queue/relaunch/cancel/concurrency/staging XCTest methods |
| `codemagic.yaml` | Project metadata, build configuration, application entry, license or documentation |
| `docs/FILE-MANIFEST.md` | Retained design/audit/verification documentation |
| `docs/MILESTONE-1.md` | M1 implementation, contracts, limits and pending cloud/device acceptance |
| `docs/MILESTONE-2.md` | M2 implementation, dependency decisions, verification and explicit cloud/device boundaries |
| `docs/VALIDATION.md` | Retained design/audit/verification documentation |
| `docs/m1-windows-verification.txt` | Actual M1 Windows verifier, Bash and grammar-check outputs |
| `docs/m2-swift-test.txt` | Actual Swift 6.1.2 Linux warnings-as-errors compile/XCTest execution output; three platform skips |
| `docs/m2-windows-verification.txt` | Actual Python/-S/Shell/source audit and grammar verification output |
| `docs/windows-verification.txt` | Retained design/audit/verification documentation |
| `project.yml` | Project metadata, build configuration, application entry, license or documentation |
| `scripts/audit-embedded-frameworks.py` | Audit embedded arm64/iPhoneOS dylibs, rpaths, minimum OS, signatures and binary SHA-256 |
| `scripts/build-unsigned-ipa.sh` | Reproducible build, generation or verification script |
| `scripts/generate-assets.py` | Reproducible build, generation or verification script |
| `scripts/install-xcodegen.sh` | Reproducible build, generation or verification script |
| `scripts/verify-ios.py` | Reproducible build, generation or verification script |
| `scripts/verify-smb-package.py` | Validate actual fetched AMSMB2/libsmb2 commits, product manifests and SwiftPM lock pins |
