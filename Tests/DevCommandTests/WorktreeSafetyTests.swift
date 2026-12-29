import XCTest
@testable import DevCommand

final class WorktreeSafetyTests: XCTestCase {
    private func fixture(in root: URL) async throws -> WorktreeStatus {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let linked = root.appendingPathComponent("linked").path
        try Data("fixture\n".utf8).write(to: root.appendingPathComponent("tracked"))
        for args in [
            ["init", "-b", "main"],
            ["add", "--", "tracked"],
            ["-c", "user.name=Fixture", "-c", "user.email=test@example.org", "-c", "commit.gpgsign=false", "commit", "-m", "fixture"],
            ["worktree", "add", "-b", "fixture", linked],
            ["config", "filter.lfs.clean", "false"],
            ["config", "filter.lfs.smudge", "false"],
            ["config", "filter.lfs.process", "false"],
            ["config", "filter.lfs.required", "true"]
        ] {
            let result = await Shell.run(WorktreeService.git, ["-c", "core.hooksPath=/dev/null"] + args, cwd: root.path)
            XCTAssertTrue(result.ok, result.stderr)
        }
        let repo = await WorktreeService.repository(at: root.path)
        let entry = try XCTUnwrap(repo.worktrees.first)
        return await WorktreeService.status(of: entry, in: repo, busyPaths: ["/elsewhere"])
    }

    func testOnlyDisabledLFSFiltersAreAccepted() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let row = try await fixture(in: root)
        XCTAssertTrue(WorktreeService.isBulkRemovable(row))
        for key in ["clean", "smudge", "process", "required"] {
            let value = await WorktreeService.run(["config", "--get", "filter.lfs.\(key)"], in: row.id)
            XCTAssertTrue(value.ok)
            XCTAssertEqual(value.stdout, key == "required" ? "false\n" : "\n")
        }
        let result = await Shell.run(WorktreeService.git, ["config", "filter.other.smudge", "false"], cwd: root.path)
        XCTAssertTrue(result.ok)
        let updated = await WorktreeService.recheck(row, busyPaths: ["/elsewhere"])
        let blocked = try XCTUnwrap(updated)
        XCTAssertNil(blocked.uncommitted)
        XCTAssertTrue(blocked.protectedFiles)
        XCTAssertFalse(WorktreeService.isBulkRemovable(blocked))
    }

    func testReplacementDirectoryInvalidatesReview() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let row = try await fixture(in: root)
        let previous = root.appendingPathComponent("previous").path
        try fm.moveItem(atPath: row.id, toPath: previous)
        try fm.copyItem(atPath: previous, toPath: row.id)
        let checked = await WorktreeService.recheck(row, busyPaths: ["/elsewhere"])
        XCTAssertNil(checked)
    }

    func testCopiedPointerIsNotARegisteredCheckout() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let row = try await fixture(in: root)
        let second = root.appendingPathComponent("second").path
        let added = await WorktreeService.run(["worktree", "add", "-b", "second", second], in: root.path)
        XCTAssertTrue(added.ok, added.stderr)
        let pointer = try Data(contentsOf: URL(fileURLWithPath: second + "/.git"))
        try pointer.write(to: URL(fileURLWithPath: row.id + "/.git"))
        let checked = await WorktreeService.recheck(row, busyPaths: ["/elsewhere"])
        XCTAssertFalse(checked.map(WorktreeService.isBulkRemovable) ?? false)
    }

    func testIncompleteMeasurementBlocksInstallAndCheckout() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        var row = try await fixture(in: root)
        XCTAssertEqual(row.directoryKey, DirectoryKey(row.id))
        row.measurementFailed = true
        XCTAssertFalse(WorktreeService.isBulkRemovable(row))
        row.dependencies = .local(bytes: 4096, identity: 1, fingerprint: "fixture")
        XCTAssertFalse(row.canTrim)
        XCTAssertEqual(row.protectionReason, "Size unavailable")
        let checked = await WorktreeService.recheck(row, busyPaths: ["/elsewhere"])
        XCTAssertNil(checked)
    }
}
