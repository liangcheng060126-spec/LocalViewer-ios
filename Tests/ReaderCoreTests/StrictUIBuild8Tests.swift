import XCTest
@testable import ReaderCore

final class StrictThemeBaselineTests: XCTestCase {
    func testNewInstallUsesDynamicForBothModes() {
        let config = ThemeConfiguration()
        XCTAssertEqual(config.mode, .system); XCTAssertEqual(config.lightPalette, 0); XCTAssertEqual(config.darkPalette, 0)
        XCTAssertEqual(ThemeRules.colors(config, systemDark: false).background.hex, 0xF9F8FE)
        XCTAssertEqual(ThemeRules.colors(config, systemDark: false).accent.hex, 0x4D5C93)
    }
    func testDynamicColorfulDarkNeverInheritsGlacier() {
        for colorful in [false, true] {
            var config = ThemeConfiguration(); config.colorfulDark = colorful
            let value = LVThemePalette.resolve(config, systemDark: true)
            XCTAssertEqual([value.surface, value.surfaceContainerLowest, value.surfaceContainerLow, value.surfaceContainer, value.surfaceContainerHigh, value.surfaceContainerHighest, value.surfaceVariant, value.surfaceDim, value.surfaceBright].map(\.hex),
                           [0x2A2A2A, 0x1E1E1E, 0x262626, 0x303030, 0x383838, 0x424242, 0x3A3A3A, 0x222222, 0x3C3C3C])
            XCTAssertEqual(value.primary.hex, 0xB8C4FF); XCTAssertEqual(value.secondaryContainer.hex, 0x424659)
            XCTAssertEqual(value.onSecondaryContainer.hex, 0xDFE1FA)
        }
    }
    func testDynamicLightCompleteNeutrals() {
        let value = LVThemePalette.resolve(ThemeConfiguration(), systemDark: false)
        XCTAssertEqual([value.surfaceContainerLowest, value.surfaceContainerLow, value.surfaceContainer, value.surfaceContainerHigh, value.surfaceContainerHighest, value.surfaceVariant, value.surfaceDim, value.surfaceBright, value.outline, value.outlineVariant].map(\.hex),
                       [0xFFFFFF, 0xF3F2F8, 0xEEEDF3, 0xE8E7ED, 0xE2E1E7, 0xE2E1E7, 0xDAD9DF, 0xF9F8FE, 0x777680, 0xC7C5D0])
    }
    func testDynamicReaderAndUIResolveIdentically() {
        for dark in [true, false] {
            for colorful in [true, false] {
                var config = ThemeConfiguration(); config.colorfulDark = colorful
                XCTAssertEqual(ThemeRules.colors(config, systemDark: dark), LVThemePalette.resolve(config, systemDark: dark).readerColors)
            }
        }
    }
    func testUnknownIDsUseIndependentDynamic() {
        var config = ThemeConfiguration(); config.lightPalette = 999; config.darkPalette = 999
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: false), LVThemePalette.resolve(ThemeConfiguration(), systemDark: false))
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true), LVThemePalette.resolve(ThemeConfiguration(), systemDark: true))
    }
    func testAMOLEDAndColorfulPriorityForDynamic() {
        var config = ThemeConfiguration(); config.amoled = true; config.colorfulDark = false
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true).surface.hex, 0)
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true).onSurface.hex, 0xFFFFFF)
        config.colorfulDark = true
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true).surface.hex, 0x2A2A2A)
    }
    func testInverseAndErrorRolesHaveReadableForegrounds() {
        for dark in [true, false] {
            let value = LVThemePalette.resolve(ThemeConfiguration(), systemDark: dark)
            XCTAssertGreaterThan(LVThemePalette.contrast(value.error, value.onError), 4.5)
            XCTAssertGreaterThan(LVThemePalette.contrast(value.inverseSurface, value.inverseOnSurface), 4.5)
            XCTAssertNotEqual(value.inversePrimary, value.primary)
        }
    }
    func testPaletteListsMatchOriginalSolarizedFiltering() {
        XCTAssertEqual(ThemeMenuRules.light, [0, 1] + Array(3...69))
        XCTAssertEqual(ThemeMenuRules.dark, [-1, 0, 2] + Array(3...69))
    }
    func testBuiltInInverseRolesUseOriginalShiftedShades() {
        var config = ThemePersistence.legacyDefault
        let light = LVThemePalette.resolve(config, systemDark: false)
        XCTAssertEqual(light.inverseSurface.hex, 0x2F3E46); XCTAssertEqual(light.inverseOnSurface.hex, 0xCAD2C5)
        XCTAssertEqual(light.inversePrimary.hex, 0x84A98C)
        config.mode = .dark
        let dark = LVThemePalette.resolve(config, systemDark: false)
        XCTAssertEqual(dark.inverseSurface.hex, 0xF7FBFF); XCTAssertEqual(dark.inverseOnSurface.hex, 0x2D4A53)
        XCTAssertEqual(dark.inversePrimary.hex, 0x86B3C4)
    }
    func testLightWrapsInBothDirections() {
        var config = ThemeConfiguration(); config.mode = .light
        config = ThemeMenuRules.move(config, systemDark: true, delta: -1); XCTAssertEqual(config.lightPalette, 69)
        config = ThemeMenuRules.move(config, systemDark: true, delta: 1); XCTAssertEqual(config.lightPalette, 0)
    }
    func testDarkWrapsAndSkipsFollow() {
        var config = ThemeConfiguration(); config.mode = .dark
        config = ThemeMenuRules.move(config, systemDark: false, delta: -1); XCTAssertEqual(config.darkPalette, 69)
        config = ThemeMenuRules.move(config, systemDark: false, delta: 1); XCTAssertEqual(config.darkPalette, 0)
        config = ThemeMenuRules.move(config, systemDark: false, delta: 1); XCTAssertEqual(config.darkPalette, 2)
        XCTAssertEqual(config.lightPalette, 0)
    }
    func testDarkFollowMovesLightInstead() {
        var config = ThemeConfiguration(); config.mode = .dark; config.darkPalette = -1
        let next = ThemeMenuRules.move(config, systemDark: false, delta: 1)
        XCTAssertEqual(next.darkPalette, -1); XCTAssertEqual(next.lightPalette, 1)
        XCTAssertEqual(ThemeRules.selection(next, dark: true), 2)
    }
}

final class StrictThemeMigrationTests: XCTestCase {
    private func store() -> UserDefaults { UserDefaults(suiteName: "strict-ui-test-" + UUID().uuidString)! }
    private func set(_ value: ThemeConfiguration, in defaults: UserDefaults) throws { defaults.set(try JSONEncoder().encode(value), forKey: ThemePersistence.key) }
    func testMissingConfigurationDoesNotFabricateUserSelection() {
        let defaults = store()
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemeConfiguration())
        XCTAssertNil(defaults.object(forKey: ThemePersistence.key)); XCTAssertNil(defaults.object(forKey: ThemePersistence.originKey))
        XCTAssertEqual(defaults.integer(forKey: ThemePersistence.migrationKey), 1)
    }
    func testCompleteOldDefaultMigratesOnce() throws {
        let defaults = store(); try set(ThemePersistence.legacyDefault, in: defaults)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemeConfiguration())
        XCTAssertEqual(defaults.string(forKey: ThemePersistence.originKey), "migration")
        try set(ThemePersistence.legacyDefault, in: defaults)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemePersistence.legacyDefault)
    }
    func testEverySingleChangedFieldPreservesOldConfiguration() throws {
        var cases: [ThemeConfiguration] = []
        var config = ThemePersistence.legacyDefault; config.mode = .dark; cases.append(config)
        config = ThemePersistence.legacyDefault; config.lightPalette = 23; cases.append(config)
        config = ThemePersistence.legacyDefault; config.darkPalette = -1; cases.append(config)
        config = ThemePersistence.legacyDefault; config.colorfulDark = false; cases.append(config)
        config = ThemePersistence.legacyDefault; config.amoled = true; cases.append(config)
        config = ThemePersistence.legacyDefault; config.defaultBackground = true; cases.append(config)
        for value in cases {
            let defaults = store(); try set(value, in: defaults)
            XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), value)
        }
    }
    func testExplicitManualLegacyPaletteSurvivesRestart() {
        let defaults = store(); ThemePersistence.saveUser(ThemePersistence.legacyDefault, defaults: defaults)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemePersistence.legacyDefault)
        XCTAssertEqual(defaults.string(forKey: ThemePersistence.originKey), "user")
    }
    func testExplicitOriginPreventsMigrationEvenWithoutMarker() throws {
        let defaults = store(); try set(ThemePersistence.legacyDefault, in: defaults)
        defaults.set("user", forKey: ThemePersistence.originKey)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemePersistence.legacyDefault)
    }
    func testOldBackupRestorePreservesLegacyFingerprint() throws {
        let defaults = store()
        let bytes = try JSONEncoder().encode(ThemePersistence.legacyDefault)
        try BackupPreferences.apply([ThemePersistence.key: .data(bytes)], defaults: defaults, replace: false)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemePersistence.legacyDefault)
        XCTAssertEqual(defaults.string(forKey: ThemePersistence.originKey), "restore")
    }
    func testRestoreRetainsUserChosenPalettes() throws {
        let defaults = store(); var value = ThemeConfiguration(); value.lightPalette = 69; value.darkPalette = 3
        try BackupPreferences.apply([ThemePersistence.key: .data(JSONEncoder().encode(value))], defaults: defaults, replace: true)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), value)
    }
    func testReloadDoesNotMigrateOrMarkUserEdited() throws {
        let defaults = store(); try set(ThemePersistence.legacyDefault, in: defaults)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: false), ThemePersistence.legacyDefault)
        XCTAssertNil(defaults.object(forKey: ThemePersistence.originKey)); XCTAssertEqual(defaults.integer(forKey: ThemePersistence.migrationKey), 0)
    }
    func testCorruptConfigurationIsNotOverwritten() {
        let defaults = store(), bytes = Data([0, 255, 128]); defaults.set(bytes, forKey: ThemePersistence.key)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemeConfiguration())
        XCTAssertEqual(defaults.data(forKey: ThemePersistence.key), bytes)
        XCTAssertEqual(defaults.integer(forKey: ThemePersistence.migrationKey), 0)
    }
    func testIncompleteConfigurationIsNotMistakenForFactoryDefault() {
        let defaults = store(), bytes = Data(#"{"lightPalette":22,"darkPalette":21}"#.utf8)
        defaults.set(bytes, forKey: ThemePersistence.key)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemeConfiguration())
        XCTAssertEqual(defaults.data(forKey: ThemePersistence.key), bytes)
    }
    func testWrongStoredTypeIsRetained() {
        let defaults = store(); defaults.set("damaged", forKey: ThemePersistence.key)
        XCTAssertEqual(ThemePersistence.load(defaults, migrate: true), ThemeConfiguration())
        XCTAssertEqual(defaults.string(forKey: ThemePersistence.key), "damaged")
    }
    func testGridCardsBackUpIndependentlyOfGridLayout() throws {
        let defaults = store()
        try BackupPreferences.apply(["browser_grid": .boolean(false), "browser_grid_cards": .boolean(true)], defaults: defaults, replace: false)
        let capture = try BackupPreferences.capture(defaults)
        XCTAssertEqual(capture["browser_grid"], .boolean(false)); XCTAssertEqual(capture["browser_grid_cards"], .boolean(true))
    }
    func testInvalidGridCardsValueIsRejected() {
        XCTAssertThrowsError(try BackupPreferences.validate(["browser_grid_cards": .integer(1)]))
    }
}

final class StrictSourcePresentationTests: XCTestCase {
    func testTenSourceActionsInOriginalOrder() {
        XCTAssertEqual(SourceAccessAction.allCases, [.smb, .webDAV, .catalog, .openList, .deviceMedia, .deviceMusic, .folderMedia, .folderFiles, .backup, .theme])
        XCTAssertEqual(SourceAccessAction.allCases.filter { $0.summary != nil }, SourceUIRules.local)
    }
    func testBothNetworkChooserOrders() {
        XCTAssertEqual(SourceUIRules.network(includeSMB: false), [.opds, .plex, .jellyfin, .emby, .navidrome])
        XCTAssertEqual(SourceUIRules.network(includeSMB: true), [.smb, .opds, .plex, .jellyfin, .emby, .navidrome])
    }
    func testSMBHostPortAndSharePathMapToRealProviderFields() throws {
        var source = NetworkSource(); source.kind = .smb
        let value = try SourceUIRules.smb(host: "files.invalid", port: "445", path: "Media/Books", source: source)
        XCTAssertEqual(value.name, "files.invalid"); XCTAssertEqual(value.share, "Media"); XCTAssertEqual(value.subpath, "Books")
        XCTAssertEqual(try value.baseURL.port, 445)
    }
    func testSMBEmptyShareListsServerAndRetainsCustomName() throws {
        var source = NetworkSource(); source.kind = .smb; source.name = "Library"
        let value = try SourceUIRules.smb(host: "files.invalid", port: "1445", path: "", source: source)
        XCTAssertEqual(value.share, ""); XCTAssertEqual(value.subpath, ""); XCTAssertEqual(value.name, "Library")
        XCTAssertEqual(try value.baseURL.port, 1445)
    }
    func testSMBRejectsInvalidPortAndTraversal() {
        var source = NetworkSource(); source.kind = .smb
        for port in ["", "0", "65536", "invalid"] { XCTAssertThrowsError(try SourceUIRules.smb(host: "files.invalid", port: port, path: "", source: source)) }
        XCTAssertThrowsError(try SourceUIRules.smb(host: "files.invalid", port: "445", path: "Media/../private", source: source))
    }
    func testWebDAVPathPrefixActuallyChangesRequestRoot() throws {
        var source = NetworkSource(); source.kind = .webDAV; source.address = "https://files.invalid/dav/"; source.name = "Files"; source.subpath = "Media/Books"
        XCTAssertEqual(try source.baseURL.absoluteString, "https://files.invalid/dav/Media/Books")
        XCTAssertEqual(try NetworkPolicy.child("one.jpg", base: source.baseURL).path, "/dav/Media/Books/one.jpg")
    }
    func testWebDAVPrefixRetainsNetworkSecurityBoundary() {
        var source = NetworkSource(); source.kind = .webDAV; source.address = "http://files.invalid/"; source.name = "Files"; source.subpath = "books"
        XCTAssertThrowsError(try source.baseURL)
        source.allowHTTP = true; source.subpath = "../outside"
        XCTAssertThrowsError(try source.baseURL)
    }
    func testEditorTitlesAreProtocolSpecific() {
        XCTAssertEqual(SourceUIRules.title(.smb, editing: false), "network_add_smb")
        XCTAssertEqual(SourceUIRules.title(.smb, editing: true), "network_edit_smb")
        XCTAssertEqual(SourceUIRules.title(.webDAV, editing: true), "webdav_edit")
        XCTAssertEqual(SourceUIRules.title(.opds, editing: true), "opds_edit")
        XCTAssertEqual(SourceUIRules.title(.plex, editing: false), "network_kind_plex")
    }
    func testHistoryDisplayOrderDoesNotChangePersistentIDs() {
        XCTAssertEqual(HistoryCategory.displayOrder.map(\.rawValue), [0, 3, 4, 5, 1, 6, 7, 8, 2])
        XCTAssertEqual(HistoryCategory(rawValue: 1), .ebooks); XCTAssertEqual(HistoryCategory(rawValue: 2), .all)
    }
    func testBrowseDisplayOrderDoesNotChangePersistentIDs() {
        XCTAssertEqual(BrowseMode.displayOrder, [.automatic, .media, .gallery, .music, .video, .documents, .folders])
        XCTAssertEqual(BrowseMode(rawValue: 0), .gallery); XCTAssertEqual(BrowseMode(rawValue: 5), .automatic)
    }
    func testCenteredDialogAndBottomCornerContracts() {
        XCTAssertEqual(LVPresentationRules.basicRadius, 24); XCTAssertEqual(LVPresentationRules.alertRadius, 28)
        XCTAssertEqual(LVPresentationRules.bottomTopRadius, 28)
        XCTAssertEqual(LVPresentationRules.bottomLeftRadius, 0); XCTAssertEqual(LVPresentationRules.bottomRightRadius, 0)
    }
    func testPhoneTaskSizesRespectSmallAndLandscapeScreens() {
        let portrait = LVPresentationRules.taskSize(width: 343, height: 700, tablet: false)
        XCTAssertEqual(portrait.width, 306); XCTAssertEqual(portrait.height, 480)
        let landscape = LVPresentationRules.taskSize(width: 700, height: 280, tablet: false)
        XCTAssertEqual(landscape.width, 350); XCTAssertEqual(landscape.height, 280)
    }
    func testTabletTaskSizesMatchBothOrientations() {
        let portrait = LVPresentationRules.taskSize(width: 800, height: 1000, tablet: true)
        XCTAssertEqual(portrait.width, 400); XCTAssertEqual(portrait.height, 500)
        let landscape = LVPresentationRules.taskSize(width: 1200, height: 800, tablet: true)
        XCTAssertEqual(landscape.width, 480); XCTAssertEqual(landscape.height, 800 * 2 / 3, accuracy: 0.001)
    }
    func testReaderBottomSheetHeightAndPhotoWallThreshold() {
        XCTAssertEqual(LVPresentationRules.readerHeight(width: 400, height: 800, tablet: false, photos: false, count: 0), 560)
        XCTAssertEqual(LVPresentationRules.readerHeight(width: 800, height: 1000, tablet: true, photos: false, count: 0), 500)
        XCTAssertEqual(LVPresentationRules.readerHeight(width: 800, height: 400, tablet: false, photos: false, count: 0), 400)
        XCTAssertEqual(LVPresentationRules.readerHeight(width: 400, height: 800, tablet: false, photos: true, count: 39), 560)
        XCTAssertEqual(LVPresentationRules.readerHeight(width: 400, height: 800, tablet: false, photos: true, count: 40), 800)
    }
}
