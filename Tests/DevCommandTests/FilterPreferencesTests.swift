import XCTest
@testable import DevCommand

final class FilterPreferencesTests: XCTestCase {
    func testRememberingIsOptInAndKeepsTheExistingPortsPreference() throws {
        let defaults = try settingsDefaults()
        XCTAssertEqual(FilterPreferences(layoutDefaults: defaults), FilterPreferences())
        defaults.set(false, forKey: "hideSystemPorts")
        let migrated = FilterPreferences(layoutDefaults: defaults)
        XCTAssertFalse(migrated.remember)
        XCTAssertFalse(migrated.hideSystem)
        XCTAssertFalse(migrated.includeIdle)
        XCTAssertEqual(migrated.storageAgent, .all)
        XCTAssertFalse(migrated.eligibleOnly)
    }

    @MainActor func testPanelChoicesPersistAcrossRelaunchAndCanBeSwitchedOff() throws {
        let defaults = try settingsDefaults()
        let settings = SettingsStore(layoutDefaults: defaults)
        settings.filters.remember = true
        settings.filters.includeIdle = true
        settings.filters.hideSystem = false
        settings.filters.storageAgent = .codex
        settings.filters.eligibleOnly = true
        let relaunched = SettingsStore(layoutDefaults: defaults)
        XCTAssertEqual(relaunched.filters, settings.filters)
        relaunched.filters.remember = false
        let restored = SettingsStore(layoutDefaults: defaults)
        XCTAssertFalse(restored.filters.remember)
        XCTAssertFalse(restored.filters.includeIdle)
        XCTAssertTrue(restored.filters.hideSystem)
        XCTAssertEqual(restored.filters.storageAgent, .all)
        XCTAssertFalse(restored.filters.eligibleOnly)
    }

    func testDisabledChangesDoNotReplaceTheLegacyPortsChoiceOrCarryOver() throws {
        let defaults = try settingsDefaults()
        defaults.set(false, forKey: "hideSystemPorts")
        let filters = FilterPreferences(includeIdle: true, hideSystem: true, storageAgent: .git, eligibleOnly: true)
        filters.save(to: defaults)
        XCTAssertEqual(FilterPreferences(layoutDefaults: defaults), FilterPreferences(hideSystem: false))
        XCTAssertEqual(defaults.object(forKey: "hideSystemPorts") as? Bool, false)
    }

    func testOnlyDisplayChoicesArePortableAndAgentIsRestricted() throws {
        let filters = FilterPreferences(remember: true, includeIdle: true, storageAgent: .claude)
        let data = try JSONEncoder().encode(filters)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["remember", "includeIdle", "hideSystem", "storageAgent", "eligibleOnly"])
        payload["storageAgent"] = "some arbitrary search query"
        XCTAssertThrowsError(try JSONDecoder().decode(FilterPreferences.self, from: JSONSerialization.data(withJSONObject: payload)))
    }
}
