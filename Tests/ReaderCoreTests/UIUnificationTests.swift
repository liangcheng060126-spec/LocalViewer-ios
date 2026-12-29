import XCTest
@testable import ReaderCore

final class LVThemeTokensTests: XCTestCase {
    private func roles(_ value: LVThemePalette) -> [UInt32] {
        [value.background, value.surfaceContainerLow, value.surfaceContainer, value.surfaceContainerHigh,
         value.surfaceContainerHighest, value.primary, value.primaryContainer, value.secondaryContainer,
         value.onSurface, value.outlineVariant].map(\.hex)
    }
    func testLight22ExactAndroidRoles() {
        let value = LVThemePalette.resolve(ThemePersistence.legacyDefault, systemDark: false)
        XCTAssertEqual(roles(value), [0xCAD2C5, 0xC3CCC0, 0xBBC7BA, 0xABBBAF, 0x97ACA0, 0x354F52, 0x84A98C, 0x7A9F86, 0x2F3E46, 0x5E8277])
        XCTAssertEqual(value.onPrimary.hex, 0xFFFFFF)
    }
    func testOrdinaryDark21ExactAndroidRoles() {
        var config = ThemePersistence.legacyDefault; config.mode = .dark; config.colorfulDark = false
        let value = LVThemePalette.resolve(config, systemDark: false)
        XCTAssertEqual(roles(value), [0x1B232A, 0x1D272F, 0x202C34, 0x23333B, 0x263B43, 0xD0E4EE, 0x2D4A53, 0x42636E, 0xF7FBFF, 0x2B464F])
        XCTAssertEqual(value.onSecondaryContainer.hex, 0xFFFFFF)
    }
    func testColorfulDark21ExactAndroidRoles() {
        let value = LVThemePalette.resolve(ThemePersistence.legacyDefault, systemDark: true)
        XCTAssertEqual(roles(value), [0x2D4A53, 0x375660, 0x42636E, 0x517480, 0x638997, 0xF7FBFF, 0x86B3C4, 0x98BFCE, 0xFFFFFF, 0x7CA8B8])
        XCTAssertEqual(value.onPrimary.hex, 0x0A0A0A)
    }
    func testAMOLEDOverridesOnlyBackgroundAndForeground() {
        var config = ThemePersistence.legacyDefault; config.mode = .dark; config.colorfulDark = false
        let original = LVThemePalette.resolve(config, systemDark: false)
        config.amoled = true
        let black = LVThemePalette.resolve(config, systemDark: false)
        XCTAssertEqual(black.background.hex, 0); XCTAssertEqual(black.surface.hex, 0); XCTAssertEqual(black.surfaceContainerLowest.hex, 0)
        XCTAssertEqual(black.onSurface.hex, 0xFFFFFF)
        XCTAssertEqual(black.surfaceContainer, original.surfaceContainer)
        XCTAssertEqual(black.surfaceContainerHigh, original.surfaceContainerHigh)
        XCTAssertEqual(black.surfaceVariant, original.surfaceVariant)
        XCTAssertEqual(black.secondaryContainer, original.secondaryContainer)
    }
    func testColorfulDarkIgnoresBothBackgroundOverrides() {
        var config = ThemePersistence.legacyDefault; config.mode = .dark
        let original = LVThemePalette.resolve(config, systemDark: false)
        config.amoled = true; config.defaultBackground = true
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: false), original)
    }
    func testScreenshotBaselineExactColors() {
        var config = ThemePersistence.legacyDefault; config.mode = .light; config.lightPalette = 0
        let value = LVThemePalette.resolve(config, systemDark: true)
        XCTAssertEqual(value.background.hex, 0xF9F8FE); XCTAssertEqual(value.surface.hex, 0xF9F8FE)
        XCTAssertEqual(value.surfaceContainer.hex, 0xEEEDF3); XCTAssertEqual(value.secondaryContainer.hex, 0xDFE1FA)
        XCTAssertEqual(value.primary.hex, 0x4D5C93); XCTAssertEqual(value.onPrimary.hex, 0xFFFFFF)
        XCTAssertEqual(value.onSecondaryContainer.hex, 0x191C32)
        XCTAssertEqual(value.onSurface.hex, 0x1C1B21); XCTAssertEqual(value.onSurfaceVariant.hex, 0x47464F)
        XCTAssertEqual(value.surfaceContainerLowest.hex, 0xFFFFFF)
    }
    func testZeroOrdinaryDarkGrays() {
        var config = ThemePersistence.legacyDefault; config.mode = .dark; config.darkPalette = 0; config.colorfulDark = false
        let value = LVThemePalette.resolve(config, systemDark: false)
        XCTAssertEqual([value.background, value.surfaceContainerLowest, value.surfaceContainerLow, value.surfaceContainer, value.surfaceContainerHigh, value.surfaceContainerHighest].map(\.hex), [0x2A2A2A, 0x1E1E1E, 0x262626, 0x303030, 0x383838, 0x424242])
        config.amoled = true
        let black = LVThemePalette.resolve(config, systemDark: false)
        XCTAssertEqual(black.background.hex, 0); XCTAssertEqual(black.surfaceContainer.hex, 0x303030)
    }
    func testDefaultBackgroundAndOverridePriority() {
        var config = ThemePersistence.legacyDefault; config.colorfulDark = false; config.defaultBackground = true
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: false).background.hex, 0xFFFFFF)
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true).background.hex, 0x2A2A2A)
        config.amoled = true
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true).background.hex, 0)
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: false).background.hex, 0xFFFFFF)
    }
    func testSolarizedPairAndForegroundExceptions() {
        var config = ThemePersistence.legacyDefault; config.lightPalette = 1; config.darkPalette = -1
        XCTAssertEqual(LVThemePalette.resolve(config, systemDark: false).onSurface.hex, 0x586E75)
        XCTAssertEqual(ThemeRules.selection(config, dark: true), 2)
        for colorful in [true, false] {
            config.colorfulDark = colorful; config.amoled = true
            let value = LVThemePalette.resolve(config, systemDark: true)
            XCTAssertEqual(value.onSurface.hex, 0x93A1A1); XCTAssertEqual(value.onSurfaceVariant.hex, 0x93A1A1)
        }
    }
    func testSystemAndExplicitModesResolveIdentically() {
        var config = ThemePersistence.legacyDefault
        let dark = LVThemePalette.resolve(config, systemDark: true), light = LVThemePalette.resolve(config, systemDark: false)
        config.mode = .dark; XCTAssertEqual(LVThemePalette.resolve(config, systemDark: false), dark)
        config.mode = .light; XCTAssertEqual(LVThemePalette.resolve(config, systemDark: true), light)
    }
    func testLowContrastSelectedIconRetainsOriginalPrimary() {
        let value = LVThemePalette.resolve(ThemePersistence.legacyDefault, systemDark: true)
        XCTAssertLessThan(LVThemePalette.contrast(value.primary, value.secondaryContainer), 3)
        XCTAssertEqual(value.selectedIcon, value.primary)
        XCTAssertEqual(value.selectedIcon, value.primary)
    }
    func testAll69PalettesKeepReadableActionsAndSelectedIcons() {
        for id in 1...69 {
            for dark in [true, false] {
                for colorful in [true, false] {
                    var config = ThemePersistence.legacyDefault; config.lightPalette = id; config.darkPalette = -1; config.colorfulDark = colorful
                    let value = LVThemePalette.resolve(config, systemDark: dark)
                    XCTAssertGreaterThanOrEqual(LVThemePalette.contrast(value.primary, value.onPrimary), 4.5, "primary \(id) \(dark) \(colorful)")
                    XCTAssertEqual(value.selectedIcon, value.primary, "indicator \(id) \(dark) \(colorful)")
                }
            }
        }
    }
    func testResolutionDoesNotMigrateSavedConfiguration() throws {
        let config = ThemePersistence.legacyDefault
        let data = try JSONEncoder().encode(config)
        _ = LVThemePalette.resolve(config, systemDark: false); _ = LVThemePalette.resolve(config, systemDark: true)
        let restored = try JSONDecoder().decode(ThemeConfiguration.self, from: data)
        XCTAssertEqual(restored, config); XCTAssertEqual(restored.lightPalette, 22); XCTAssertEqual(restored.darkPalette, 21)
        XCTAssertTrue(restored.colorfulDark); XCTAssertEqual(Palette.catalog.count, 69)
    }
    func testReaderColorContractUsesIdenticalVisibleSurfaces() {
        let value = LVThemePalette.resolve(ThemePersistence.legacyDefault, systemDark: true), reader = LVThemePalette.resolve(ThemePersistence.legacyDefault, systemDark: true).readerColors
        XCTAssertEqual(reader.background, value.background); XCTAssertEqual(reader.foreground, value.onSurface)
        XCTAssertEqual(reader.accent, value.primary)
        XCTAssertEqual(reader.surfaces, [value.surfaceContainerLow, value.surfaceContainer, value.surfaceContainerHigh, value.surfaceContainerHighest])
    }
}

final class UIPrivacyVersionTests: XCTestCase {
    func testSearchSuggestionAuthorizationTransitions() {
        let authorization = HistoryAuthorization(); var policy = HistoryPolicy()
        authorization.set(policy); XCTAssertTrue(authorization.permitsSearch())
        policy.recordSearches = false; authorization.set(policy); XCTAssertFalse(authorization.permitsSearch())
        policy.recordSearches = true; policy.enabled = false; authorization.set(policy); XCTAssertFalse(authorization.permitsSearch())
        policy.enabled = true; authorization.set(policy); XCTAssertTrue(authorization.permitsSearch())
    }
    func testBuild8ReportRetainsExactNineFieldWhitelist() throws {
        let report = DiagnosticReport(channel: .local, device: .iphone, systemMajor: 18, systemMinor: 0, physical: true, statuses: [:])
        XCTAssertEqual(report.appVersion, "1.1.4"); XCTAssertEqual(report.build, 11)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try report.json().utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["schema_version", "app_version", "build", "rules_version", "build_channel", "device_class", "system_version", "is_physical_device", "probes"])
        XCTAssertEqual(object.count, 9)
    }
    func testForegroundAppearanceRefreshCannotUnlockUnauthenticatedContent() {
        var policy = PrivacyPolicy(); policy.appLock = true; policy.unlockDelaySeconds = 60
        var lock = PrivacyLockMachine(enabled: true)
        let now = Date(timeIntervalSince1970: 100)
        lock.active(policy: policy, now: now)
        // A root redraw / foreground refresh retains the authentication request.
        let generation = lock.begin()
        XCTAssertNotNil(generation)
        lock.active(policy: policy, now: now.addingTimeInterval(1))
        XCTAssertEqual(lock.state, .authenticating)
        lock.background()
        if let generation = generation { lock.complete(generation, success: true) }
        XCTAssertEqual(lock.state, .locked)
    }
}
