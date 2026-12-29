import XCTest
@testable import DevCommand

extension XCTestCase {
    func settingsDefaults() throws -> UserDefaults {
        let suite = "DevCommandTests.settings." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}

final class SettingsStoreTests: XCTestCase {
    @MainActor func testAppearanceFollowsSystemByDefaultAndRemembersAnExplicitChoice() throws {
        let defaults = try settingsDefaults()
        let settings = SettingsStore(layoutDefaults: defaults)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertNil(settings.appearance.nativeAppearance)
        settings.appearance = .dark
        XCTAssertEqual(SettingsStore(layoutDefaults: defaults).appearance.nativeAppearance?.name, .darkAqua)
        settings.appearance = .light
        XCTAssertEqual(SettingsStore(layoutDefaults: defaults).appearance.nativeAppearance?.name, .aqua)
        settings.appearance = .system
        XCTAssertNil(SettingsStore(layoutDefaults: defaults).appearance.nativeAppearance)
    }

    @MainActor func testRestoreOrderIsScopedAndKeepsHiddenItemsAndAppearance() throws {
        let defaults = try settingsDefaults()
        let settings = SettingsStore(layoutDefaults: defaults)
        settings.toggleSection(.ports, false)
        settings.toggleSection(.worktrees, true)
        settings.toggleTool(.timestamp, false)
        settings.appearance = .dark
        settings.moveSections(from: [0], to: 3)
        settings.moveTools(from: [0], to: 3)
        let customTools = settings.orderedTools()
        XCTAssertNotEqual(customTools, DevTool.allCases)
        XCTAssertNotEqual(settings.orderedSections(), DeckSection.allCases)

        settings.restorePanelOrder()
        XCTAssertEqual(settings.orderedSections(), DeckSection.allCases)
        XCTAssertEqual(settings.orderedTools(), customTools)
        XCTAssertEqual(DeckSection.sims.shortcut(in: settings.visibleSections), 2)
        settings.moveSections(from: [1], to: 4)
        let customPanels = settings.orderedSections()
        settings.restoreToolOrder()

        let saved = SettingsStore(layoutDefaults: defaults)
        XCTAssertEqual(saved.orderedSections(), customPanels)
        XCTAssertEqual(saved.orderedTools(), DevTool.allCases)
        XCTAssertFalse(saved.sectionEnabled(.ports))
        XCTAssertTrue(saved.sectionEnabled(.worktrees))
        XCTAssertFalse(saved.toolEnabled(.timestamp))
        XCTAssertEqual(saved.appearance, .dark)
    }

    /// Upgrading keeps the user's order and slots each new tool in beside its neighbours, rather
    /// than dumping new converters at the bottom below the maintenance actions.
    func testReconciledSlotsNewIDsNextToTheirDefaultNeighbour() {
        let defaults = ["uuid", "timestamp", "base64", "urlEncode", "jwt", "sha256", "json", "derivedData", "killNode"]
        let stored = ["uuid", "timestamp", "base64", "jwt", "derivedData", "killNode"]   // saved before the new tools
        XCTAssertEqual(SettingsStore.reconciled(stored, defaults: defaults),
                       ["uuid", "timestamp", "base64", "urlEncode", "jwt", "sha256", "json", "derivedData", "killNode"])
    }

    func testReconciledKeepsACustomOrder() {
        let defaults = ["a", "b", "c", "d"]
        XCTAssertEqual(SettingsStore.reconciled(["c", "a"], defaults: defaults), ["c", "d", "a", "b"])
        XCTAssertEqual(SettingsStore.reconciled(["d", "c", "b", "a"], defaults: defaults), ["d", "c", "b", "a"])
    }

    func testReconciledHandlesEmptyAndLeadingAdditions() {
        XCTAssertEqual(SettingsStore.reconciled([], defaults: ["a", "b"]), ["a", "b"])
        XCTAssertEqual(SettingsStore.reconciled(["b"], defaults: ["a", "b"]), ["a", "b"])   // a new first item leads
    }
}
