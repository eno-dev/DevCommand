import SwiftUI
import XCTest
@testable import DevCommand

final class MenuSettingsTests: XCTestCase {
    @MainActor func testMenuOpensToLastUsedOrChosenVisiblePanel() throws {
        let defaults = try settingsDefaults()
        let settings = SettingsStore(layoutDefaults: defaults)
        XCTAssertNil(settings.openingPanel)
        XCTAssertEqual(settings.panelToOpen(last: .tools), .tools)
        settings.openingPanel = .storage
        let saved = SettingsStore(layoutDefaults: defaults)
        XCTAssertEqual(saved.panelToOpen(last: .tools), .storage)
        saved.toggleSection(.storage, false)
        XCTAssertNil(saved.openingPanel)
        XCTAssertEqual(saved.panelToOpen(last: .ports), .ports)
        XCTAssertNil(SettingsStore(layoutDefaults: defaults).openingPanel)
        saved.moveSections(from: [2], to: 0)
        XCTAssertEqual(saved.panelToOpen(last: .storage), .sims)
        saved.enabledSections = []
        XCTAssertNil(saved.panelToOpen(last: .home))
    }

    @MainActor func testCompactDensityShrinksRenderedRowsWithoutChangingWidth() throws {
        _ = NSApplication.shared
        let defaults = try settingsDefaults()
        let settings = SettingsStore(layoutDefaults: defaults)
        XCTAssertEqual(settings.density, .comfortable)
        func size(_ density: DisplayDensity) -> CGSize {
            NSHostingView(rootView: Text("Example").frame(width: 180, height: 32)
                .rowInsets().environment(\.displayDensity, density)).fittingSize
        }
        let normal = size(settings.density)
        settings.density = .compact
        let saved = SettingsStore(layoutDefaults: defaults)
        XCTAssertEqual(saved.density, .compact)
        let compact = size(saved.density)
        XCTAssertEqual(normal.height, 54)
        XCTAssertEqual(compact.width, normal.width)
        XCTAssertLessThan(compact.height, normal.height)
        XCTAssertGreaterThanOrEqual(compact.height, 40)
    }

    func testSearchCoversEveryToolAndPanelAndRespectsAvailableActions() {
        let all = SettingsSearch.results("  ", build: .current)
        XCTAssertTrue(all.isEmpty)
        for panel in DeckSection.allCases {
            XCTAssertTrue(SettingsSearch.results(panel.rawValue).contains { $0.page == .panels && $0.key == panel.id })
        }
        for tool in DevTool.allCases {
            XCTAssertTrue(SettingsSearch.results(tool.title).contains { $0.page == .tools && $0.key == tool.id })
        }
        let preview = SettingsBuild(bundleID: "com.eno.devcommand.preview", url: URL(fileURLWithPath: "/DevCommand.app"))
        XCTAssertTrue(SettingsSearch.results("uninstall", build: preview).isEmpty)
        XCTAssertTrue(SettingsSearch.results("updates", build: preview).isEmpty)
        let installed = SettingsBuild(bundleID: "com.eno.devcommand.preview.settings",
                                      url: URL(fileURLWithPath: "/DevCommand Settings Preview.app"))
        XCTAssertTrue(installed.isPreview)
        XCTAssertFalse(installed.canUninstall)
        XCTAssertTrue(SettingsSearch.results("updates", build: installed).isEmpty)
    }

    func testSearchMatchesAliasesAndWordsInAnyOrder() {
        XCTAssertEqual(SettingsSearch.results("  COMPACT   rows ").first?.key, "density")
        XCTAssertEqual(SettingsSearch.results("default panel").first?.key, "opening")
        XCTAssertEqual(SettingsSearch.results("idle").first?.key, "filters")
        XCTAssertEqual(SettingsSearch.results("preferences import").first?.key, "transfer")
        XCTAssertEqual(SettingsSearch.results("public ip").first?.key, "privacy")
        XCTAssertEqual(SettingsSearch.results("dark").first?.key, "appearance")
        XCTAssertTrue(SettingsSearch.results("unknownxyz").isEmpty)
    }
}
