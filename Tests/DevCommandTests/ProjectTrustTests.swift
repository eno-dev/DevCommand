import XCTest
@testable import DevCommand

final class ProjectTrustTests: XCTestCase {
    private let fm = FileManager.default

    private func temporaryFolder() throws -> String {
        let root = "/private/tmp/devcommand-trust-" + UUID().uuidString
        try fm.createDirectory(atPath: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: root) }
        return root
    }

    func testMetroRestartOnlySelectsTheExpectedPortInTheExactFolder() {
        let unrelated = ActiveBundler(pid: 234, port: 8081, cwd: "/outside", projectName: "other")
        let child = ActiveBundler(pid: 235, port: 8081, cwd: "/app/.claude/worktrees/a", projectName: "linked")
        let web = ActiveBundler(pid: 236, port: 3000, cwd: "/app", projectName: "app")
        let metro = ActiveBundler(pid: 237, port: 8081, cwd: "/app", projectName: "app")
        XCTAssertNil(BundlerService.metroServer(in: [unrelated, child, web], root: "/app"))
        XCTAssertEqual(BundlerService.metroServer(in: [unrelated, child, web, metro], root: "/app"), metro)
    }

    func testTrustIsFolderSpecificAndRevocable() throws {
        let suite = "devcommand-tests-" + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let root = try temporaryFolder()
        let folder = try XCTUnwrap(ProjectTrust(root))
        XCTAssertFalse(folder.isTrusted(in: store))
        folder.remember(in: store)
        XCTAssertTrue(folder.isTrusted(in: store))
        try fm.createDirectory(atPath: root + "/nested", withIntermediateDirectories: false)
        let nested = try XCTUnwrap(ProjectTrust(root + "/nested"))
        XCTAssertFalse(nested.isTrusted(in: store))
        try fm.createSymbolicLink(atPath: root + "/symlink", withDestinationPath: nested.path)
        XCTAssertNil(ProjectTrust(root + "/symlink"))
        XCTAssertNil(ProjectTrust(root + "/../" + (root as NSString).lastPathComponent))
        ProjectTrust.revoke(root, in: store)
        XCTAssertFalse(folder.isTrusted(in: store))
    }

    func testTerminalGuardsReplacedFolderAndWholeCommandChain() async throws {
        let base = try temporaryFolder()
        let path = base + "/Eno's Project"
        try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
        let folder = try XCTUnwrap(ProjectTrust(path))
        let line = try XCTUnwrap(Launch.terminalCommandLine("echo first; echo second", folder: folder, title: "Eno's Project"))
        let normal = await Shell.run("/bin/zsh", ["-f", "-c", line])
        XCTAssertTrue(normal.ok, normal.stderr)
        XCTAssertTrue(normal.stdout.contains("second"))
        XCTAssertNil(Launch.terminalCommandLine("echo a\necho b", folder: folder, title: nil))
        XCTAssertNil(Launch.terminalCommandLine("echo safe", folder: folder, title: "line\nbreak"))
        try fm.moveItem(atPath: path, toPath: base + "/moved")
        let missing = await Shell.run("/bin/zsh", ["-f", "-c", line])
        XCTAssertFalse(missing.ok)
        XCTAssertEqual(missing.stdout, "")
        try fm.createDirectory(atPath: path, withIntermediateDirectories: false)
        XCTAssertNil(Launch.terminalCommandLine("echo first", folder: folder, title: nil))
        let replaced = await Shell.run("/bin/zsh", ["-f", "-c", line])
        XCTAssertFalse(replaced.ok)
        XCTAssertEqual(replaced.stdout, "")
    }
}
