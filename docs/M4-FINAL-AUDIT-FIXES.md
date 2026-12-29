# M4 final audit fixes: 1.1.0 / build 6

Date: 2026-12-29. Repository: LocalViewer-ios-custom, local ios-custom branch. Baseline: 2f45b135fbc998e6e2850ca9996ba73e9bd4bc6d. The complete external final audit was read, including all P0/P1/P2 sections and its minimum regression table.

| Finding | Implementation | Result | Regression |
|---|---|---|---|
| P0-01 | [Core/PrivacyLockMachine.swift:4](../Core/PrivacyLockMachine.swift#L4); [App/Settings/PrivacyController.swift:10](../App/Settings/PrivacyController.swift#L10); [App/LocalViewerReaderApp.swift:10](../App/LocalViewerReaderApp.swift#L10) | Persistent locked/authenticating/unlocked states, foreground gate, independent snapshot cover, first-frame shield and authentication request generations. | FinalLockRegressionTests (8) |
| P0-02 | [Core/BrowserRules.swift:18](../Core/BrowserRules.swift#L18); [Core/BackupValidation.swift:11](../Core/BackupValidation.swift#L11); [Core/VideoGestureRules.swift:6](../Core/VideoGestureRules.swift#L6); [Core/BackupPreferences.swift:45](../Core/BackupPreferences.swift#L45) | Accept actual UI contexts, imported library root and normalized archive-member IDs; UI/backup share all 12 hold-rate choices including 0/50/75. | FinalBackupBusinessTests (10) |
| P0-03 | [Core/LibraryJournal.swift:42](../Core/LibraryJournal.swift#L42); [App/Library/LibraryStore.swift:88](../App/Library/LibraryStore.swift#L88) | Fingerprint duplicates only skip import when the real source exists. Missing originals use a replayable reattachment journal and retain book identity/progress/favorites. | FinalMediaRepairTests (6) |
| P1-01 | [Core/AutomaticHistoryPersistence.swift:3](../Core/AutomaticHistoryPersistence.swift#L3); [Core/AutomaticHistoryPersistence.swift:21](../Core/AutomaticHistoryPersistence.swift#L21); [App/Shell/AppRouter.swift:44](../App/Shell/AppRouter.swift#L44); [App/Music/MusicArtwork.swift:24](../App/Music/MusicArtwork.swift#L24) | Navigation and tag stores enforce history authorization and originating generation. Denied metadata stays volatile; resetting navigation prevents delayed bulk writes. Artwork disk writes also require authorization. | FinalAutomaticHistoryTests (4) |
| P1-02 | [Core/RestoreTransaction.swift:67](../Core/RestoreTransaction.swift#L67); [App/Backup/RestoreService.swift:39](../App/Backup/RestoreService.swift#L39); [App/Transfers/TransferCenter.swift:26](../App/Transfers/TransferCenter.swift#L26) | Validate raw/encoded rollback, final target sizes, structure and free disk before shutdown. Refuse unfinished or unknown transfer state without cancellation or staging cleanup. | FinalRestoreSafetyTests: capacity, encoding expansion and transfer guards |
| P1-03 | [Core/PersistentState.swift:53](../Core/PersistentState.swift#L53); [Core/PersistentState.swift:63](../Core/PersistentState.swift#L63); [App/Backup/RestoreService.swift:27](../App/Backup/RestoreService.swift#L27) | Acquire exclusive restore/export ownership before suspension; reject pending journal before key replacement. Transaction UUID binds encrypted snapshot to the Keychain record; cleanup only follows journal removal. Recover legacy build-5 keys too. | FinalRestoreSafetyTests: lease, crash/repeat recovery and key lifecycle |
| P1-04 | [Core/PersistentState.swift:4](../Core/PersistentState.swift#L4); [Core/RestoreTransaction.swift:83](../Core/RestoreTransaction.swift#L83); [App/Sources/NetworkWorkspace.swift:169](../App/Sources/NetworkWorkspace.swift#L169); [App/Playback/PlaybackCoordinator.swift:114](../App/Playback/PlaybackCoordinator.swift#L114) | Shared 64-MiB validated readers/writers for network sources, links, playback, queue and playlists; final serialization checked before commit. Failed startup reads cannot overwrite state through normal writers. | FinalColdLaunchMigrationTests: five files above former cold-start limits |
| P1-05 | [Core/BackupArchive.swift:38](../Core/BackupArchive.swift#L38); [Core/RestorePlan.swift:20](../Core/RestorePlan.swift#L20); [Core/RestorePlan.swift:66](../Core/RestorePlan.swift#L66); [App/Backup/RestorePreview.swift:28](../App/Backup/RestorePreview.swift#L28) | Joint ownership for cross-partition associations, retain source dependencies of unselected data, recursively scrub embedded books, retain nested snapshot provenance and merge queues. Preview counts replaced/removed associations. | FinalPartitionTests (14) |
| P1-06 | [Core/MigrationRules.swift:21](../Core/MigrationRules.swift#L21); [Core/CatalogSnapshot.swift:35](../Core/CatalogSnapshot.swift#L35); [Core/ReaderModeProgressStore.swift:18](../Core/ReaderModeProgressStore.swift#L18) | Preserve long PDFs and 64-MiB TXT offsets. Newer library wins an interrupted detached-index write, including backwards seeks; tied/older library uses detached progress for legacy compatibility. Both originals preserved. Revalidate final merged EPUB-mode count before modifying disk/defaults. | FinalColdLaunchMigrationTests: long PDF/TXT, divergent indexes, 100001 merged positions |
| P1-07 | [App/Sources/NetworkWorkspace.swift:69](../App/Sources/NetworkWorkspace.swift#L69); [Core/PersistentState.swift:46](../Core/PersistentState.swift#L46); [App/Backup/BackupService.swift:13](../App/Backup/BackupService.swift#L13) | Delete persisted/transient descriptors with their source. Startup/reload/export use the same source-filtered playback reader, including old orphan records. | FinalPartitionTests: deleted played source exports with default and full selections |
| P2-01/02 | [App/Backup/BackupSettings.swift:23](../App/Backup/BackupSettings.swift#L23); [App/Backup/BackupSettings.swift:67](../App/Backup/BackupSettings.swift#L67) | Separate export/import passwords; bind import/validation/preview to file generation; disable choosing during work. Background bounded read holds security scope until completion. | Swift frontend parse and final integration source gates; actual Files/SwiftUI UX requires iPhone |
| P2-03 | [scripts/verify-ios.py:635](../scripts/verify-ios.py#L635); [scripts/verify-ipa-permissions.py:8](../scripts/verify-ipa-permissions.py#L8); [scripts/build-unsigned-ipa.sh:105](../scripts/build-unsigned-ipa.sh#L105) | Reject empty base and translated permission strings and inspect actual packaged IPA binary plists during cloud build. | Binary-plist IPA fixture: valid accepted; empty zh-Hans Face ID rejected. Final IPA unavailable locally. |

## Executed validation

- WSL Swift 6.1.2: `swift test -Xswiftc -warnings-as-errors`; 374 tests, 370 passed, 4 existing platform skips, 0 failures, 7.236 seconds; no warning/error diagnostics. All original 317 methods retained; only the build-version assertion changed. 57 additional methods are in FinalAuditRegressionTests.swift.
- Ordinary Python and `python -S` verification: passed; exact counts and full output in m4-final-fix-windows-verification.txt and windows-verification.txt.
- `bash -n`: all three scripts passed. Swift frontend parsed all 127 implementation files with warnings-as-errors.
- New regression methods exercise actual shared production persistence, journal, planning, serialization and migration implementations with synthetic business models and on-disk files. They are not UI automation or device authentication/Keychain execution.

## Audit section five regression mapping

| Required scenario | Executed XCTest group |
|---|---|
| UI sort/grid/ratio contexts; default/full backups | FinalBackupBusinessTests: four UI context cases |
| Imported root; merge and replace | testImportedLibraryRootHistoryMergeAndReplace |
| ZIP / CBZ / TAR member positions | Three member round-trip methods |
| 0 / 50 / 75 and all other UI hold rates | testEveryUIVideoHoldRateRoundTripsIncludingDisabledSlowRates |
| Restore metadata then open original; same/renamed/repeated/interrupted/download/directory | FinalMediaRepairTests: real file reads and journal replay |
| Lock delays, cancel/failure/system interruption and repeated activation | FinalLockRegressionTests |
| Disabled history: Files, SMB, WebDAV, servers; re-enable | FinalAutomaticHistoryTests: isolated UserDefaults and tags.json presence/contents |
| Over-limit restore with transfer staging | FinalRestoreSafetyTests: preflight rejection and original staging bytes |
| Concurrent admission, crash/repeated recovery, key ownership/cleanup | FinalRestoreSafetyTests: production lease and key lifecycle with an in-memory vault adapter |
| Large restored state then cold read | Five FinalColdLaunchMigrationTests beyond old per-file limits |
| Each partition individually replaced; combinations | FinalPartitionTests: eight single-partition cases plus cross-selection cases |
| Delete a played network source then export | testDeletePlayedSourceLegacyOrphanIsFilteredForDefaultAndFullBackup |
| Long legacy PDF / text offsets / divergent indexes / combined limit | FinalColdLaunchMigrationTests |

## Retained guarantees and remaining acceptance

- Marketing version remains 1.1.0; project/diagnostic/build script/docs use build 6.
- Warnings-as-errors remain scoped only to the LocalViewerReader target. Package.resolved, PlaybackVendor.json, crypto parameters and the complete pinned xcodebuild -list command are unchanged.
- Source-only replacement keeps source definitions still referenced by unselected library/history data. Joint library+sources or history+sources replacement owns the corresponding associations; this policy is exposed by preview impact counts.
- Raw rollback files remain capped at 32 MiB. Oversized current state is rejected before session shutdown, transfer cancellation or user-data mutation. The limit is a product restriction, not a post-cancellation failure.
- macOS/Xcode iPhoneOS type checking, LocalAuthentication system behavior, real Keychain failures, app lifecycle UX, Files cloud providers and final IPA/device acceptance are pending. Linux tests and frontend parsing do not establish these.
- No push, remote build, Android repository commands or ADB operations were performed.
