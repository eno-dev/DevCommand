import XCTest
@testable import DevCommand

final class SettingsTransferTests: XCTestCase {
    @MainActor func testImportIsReadOnlyUntilAppliedAndKeepsLayoutAfterRelaunch() throws {
        let source = SettingsStore(layoutDefaults: try settingsDefaults())
        source.appearance = .dark
        source.density = .compact
        source.openingPanel = .ports
        source.filters = FilterPreferences(remember: true, includeIdle: true, hideSystem: false,
                                           storageAgent: .claude, eligibleOnly: true)
        source.moveSections(from: [0], to: 3)
        source.moveTools(from: [0], to: 3)
        source.toggleSection(.sims, false)
        source.toggleSection(.worktrees, true)
        source.toggleTool(.secret, false)
        let exported = try SettingsTransfer.export(source)
        XCTAssertEqual(try SettingsTransfer.export(source), exported)

        let destination = try settingsDefaults()
        let local = SettingsStore(layoutDefaults: destination)
        let preview = try SettingsTransfer(data: exported)
        XCTAssertEqual(local.appearance, .system)
        XCTAssertTrue(local.sectionEnabled(.sims))
        XCTAssertTrue(local.toolEnabled(.secret))
        preview.apply(to: local)
        let restored = SettingsStore(layoutDefaults: destination)
        XCTAssertEqual(restored.appearance, .dark)
        XCTAssertEqual(restored.density, .compact)
        XCTAssertEqual(restored.openingPanel, .ports)
        XCTAssertEqual(restored.filters, source.filters)
        XCTAssertEqual(restored.sectionOrder, source.sectionOrder)
        XCTAssertEqual(restored.enabledSections, source.enabledSections)
        XCTAssertEqual(restored.toolOrder, source.toolOrder)
        XCTAssertEqual(restored.enabledTools, source.enabledTools)
    }

    @MainActor func testOnlyPortablePreferencesAreExported() throws {
        let file = try exportedObject()
        let allowed: Set<String> = ["version", "appearance", "density", "openingPanel", "filters",
                                    "sectionOrder", "enabledSections", "toolOrder", "enabledTools",
                                    "editorApp", "terminalApp"]
        XCTAssertTrue(Set(file.keys).isSubset(of: allowed))
        XCTAssertEqual(file["version"] as? Int, 1)
    }

    @MainActor func testTemporaryFiltersNeverCrossMacs() throws {
        let store = SettingsStore(layoutDefaults: try settingsDefaults())
        store.filters = FilterPreferences(remember: false, includeIdle: true, storageAgent: .codex)
        let data = try SettingsTransfer.export(store)
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let filters = try XCTUnwrap(file["filters"] as? [String: Any])
        let saved = try JSONDecoder().decode(FilterPreferences.self, from: JSONSerialization.data(withJSONObject: filters))
        XCTAssertEqual(saved, FilterPreferences())
    }

    @MainActor func testInvalidVersionsUnknownIDsAndInconsistentVisibilityAreRejected() throws {
        let file = try exportedObject()
        let changes: [(String, Any)] = [
            ("version", 42), ("appearance", "other"), ("sectionOrder", ["Home", "Home"]),
            ("toolOrder", ["uuid"]), ("enabledTools", ["unknown"]), ("enabledSections", ["Ports", "Ports"]),
            ("density", "giant"), ("openingPanel", "Unknown"), ("openingPanel", "Worktrees")
        ]
        for (key, value) in changes {
            var edited = file
            edited[key] = value
            let data = try JSONSerialization.data(withJSONObject: edited)
            XCTAssertThrowsError(try SettingsTransfer(data: data), key)
        }
        XCTAssertThrowsError(try SettingsTransfer(data: Data("{}".utf8)))
        let padded = try JSONSerialization.data(withJSONObject: file) + Data(repeating: 32, count: 65_537)
        XCTAssertThrowsError(try SettingsTransfer(data: padded))
    }

    @MainActor func testUnavailableOrArbitraryAppNamesCannotReplaceLocalDefaults() throws {
        var file = try exportedObject()
        file["editorApp"] = "/tmp/Unexpected.app"
        file["terminalApp"] = "Unexpected App"
        let preview = try SettingsTransfer(data: JSONSerialization.data(withJSONObject: file))
        XCTAssertNil(preview.editorApp)
        XCTAssertNil(preview.terminalApp)
        let defaults = try settingsDefaults()
        defaults.set("Local editor", forKey: "editorApp")
        defaults.set("Local terminal", forKey: "terminalApp")
        let settings = SettingsStore(layoutDefaults: defaults)
        preview.apply(to: settings)
        XCTAssertEqual(settings.editorApp, "Local editor")
        XCTAssertEqual(settings.terminalApp, "Local terminal")
    }

    @MainActor private func exportedObject() throws -> [String: Any] {
        let store = SettingsStore(layoutDefaults: try settingsDefaults())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: SettingsTransfer.export(store)) as? [String: Any])
    }
}
