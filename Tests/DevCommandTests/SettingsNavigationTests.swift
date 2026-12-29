import XCTest
@testable import DevCommand

final class SettingsNavigationTests: XCTestCase {
    func testPanelKeysFollowVisibleOrderAfterMovingOrHidingPanels() {
        let order: [DeckSection] = [.storage, .ports, .home, .worktrees]
        let visible = order.filter { $0 != .ports }
        XCTAssertEqual(DeckSection.storage.shortcut(in: visible), 1)
        XCTAssertNil(DeckSection.ports.shortcut(in: visible))
        XCTAssertEqual(DeckSection.home.shortcut(in: visible), 2)
        XCTAssertEqual(DeckSection.worktrees.shortcut(in: visible), 3)
        XCTAssertEqual(DeckSection.worktrees.shortcut(in: [.worktrees, .home]), 1)
        XCTAssertNil(DeckSection.home.shortcut(in: []))
    }

    func testUninstallRequiresTheAppBundle() {
        XCTAssertTrue(SettingsBuild(bundleID: "com.eno.devcommand", url: app).canUninstall)
        XCTAssertFalse(SettingsBuild(bundleID: "com.eno.devcommand.preview", url: app).canUninstall)
        XCTAssertFalse(SettingsBuild(bundleID: "com.eno.devcommand", url: URL(fileURLWithPath: "/test.xctest")).canUninstall)
        XCTAssertFalse(SettingsBuild(bundleID: nil, url: app).canUninstall)
    }

    private let app = URL(fileURLWithPath: "/example/DevCommand.app")

    func testUninstallDoesNotResetSettingsWhenTrashFails() {
        let build = SettingsBuild(bundleID: "com.eno.devcommand", url: app)
        XCTAssertThrowsError(try build.uninstall(moveToTrash: { _ in
            throw CocoaError(.fileWriteVolumeReadOnly)
        }, finish: { _ in XCTFail("Preferences, login and the open app must be preserved") }))
    }

    func testOnlyTheMainAppCanFinishUninstallAfterMovingToTrash() throws {
        var calls: [String] = []
        for id in ["com.eno.devcommand.preview", "com.eno.devcommand"] {
            let build = SettingsBuild(bundleID: id, url: app)
            try build.uninstall(moveToTrash: { calls.append($0.path) }, finish: { calls.append($0) })
        }
        XCTAssertEqual(calls, [app.path, "com.eno.devcommand"])
    }
}
