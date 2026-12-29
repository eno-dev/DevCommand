import XCTest
@testable import DevCommand

final class StorageTests: XCTestCase {
    func testPressureAndOptIn() {
        let policy = StoragePolicy()
        XCTAssertFalse(policy.automatic)
        XCTAssertEqual(policy.interval, 0)
        XCTAssertEqual(policy.warning(free: 39_000_000_000, used: 0), "Critical disk space")
        XCTAssertEqual(policy.warning(free: 40_000_000_000, used: 0), "Low disk space")
        XCTAssertEqual(policy.warning(free: 100_000_000_000, used: 51_000_000_000), "Worktree budget exceeded")
        XCTAssertNil(policy.warning(free: 100_000_000_000, used: 0))
        XCTAssertNil(policy.warning(free: nil, used: 0))
    }

    func testOnlyLocalReproducibleDependenciesAreOffered() {
        var row = WorktreeStatus(repoPath: "/repo", defaultBranch: "main", currentBranch: "main",
            entry: WorktreeEntry(path: "/repo/.claude/worktrees/a", head: "abc", branch: "topic"),
            merge: .unmerged(commits: 1, prChecked: false), uncommitted: 0, lastCommit: nil, inUse: false)
        XCTAssertEqual(row.agent, "Claude")
        XCTAssertFalse(row.canTrim)
        row.dependencies = .shared
        XCTAssertFalse(row.canTrim)
        row.dependencies = .local(bytes: 123, identity: 12, fingerprint: "abc")
        XCTAssertTrue(row.canTrim)
        row.entry.isLocked = true
        XCTAssertFalse(row.canTrim)
        row.entry.isLocked = false
        row.dependencies = .local(bytes: 123, identity: 12, fingerprint: nil)
        XCTAssertFalse(row.canTrim)
    }

    func testSymlinkAndEscapedCacheRootsAreNeverCandidates() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try fm.createSymbolicLink(at: home.appendingPathComponent("Library"), withDestinationURL: home)
        XCTAssertFalse(StorageSafety.realDirectory(home.path + "/Library"))
        XCTAssertFalse(StorageSafety.allowedCache(home.path + "/other", home: home.path))
        XCTAssertFalse(StorageSafety.allowedCache(home.path + "/Library/Caches/Homebrew", home: home.path))
    }

    func testIgnoredSecretProtectsCleanCheckout() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let wt = root.path + "/linked"
        for args in [["init", "-b", "main"], ["add", ".gitignore", "package.json", "package-lock.json"], ["-c","user.name=Fixture","-c","user.email=test@example.org","-c","commit.gpgsign=false","commit","-m","fixture"], ["worktree","add","-b","test",wt]] {
            if args.first == "add" {
                try Data(".env\nnode_modules/\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
                try Data(#"{"name":"fixture"}"#.utf8).write(to: root.appendingPathComponent("package.json"))
                try Data(#"{"lockfileVersion":3,"packages":{"":{"name":"fixture"},"node_modules/one":{"version":"1.0.0","integrity":"sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="}}}"#.utf8).write(to: root.appendingPathComponent("package-lock.json"))
            }
            let result = await Shell.run(WorktreeService.git, ["-c","core.hooksPath=/dev/null"] + args, cwd: root.path)
            XCTAssertTrue(result.ok, result.stderr)
        }
        let repo = await WorktreeService.repository(at: root.path)
        let entry = try XCTUnwrap(repo.worktrees.first)
        let clean = await WorktreeService.status(of: entry, in: repo, busyPaths: ["/elsewhere"])
        XCTAssertTrue(WorktreeService.isBulkRemovable(clean), String(describing: clean))
        let modules = URL(fileURLWithPath: wt + "/node_modules")
        try fm.createDirectory(at: modules, withIntermediateDirectories: false)
        try Data(#"{"lockfileVersion":3,"packages":{"node_modules/one":{"version":"1.0.0","integrity":"sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="}}}"#.utf8).write(to: modules.appendingPathComponent(".package-lock.json"))
        let install = await WorktreeService.status(of: entry, in: repo, busyPaths: ["/elsewhere"])
        XCTAssertTrue(install.canTrim, String(describing: install))
        XCTAssertFalse(WorktreeService.isBulkRemovable(install))
        let active = await WorktreeService.status(of: entry, in: repo, busyPaths: [entry.path + "/src/app.js"])
        XCTAssertFalse(active.canTrim)
        try Data("fixture".utf8).write(to: URL(fileURLWithPath: wt + "/.env"))
        let guarded = await WorktreeService.status(of: entry, in: repo, busyPaths: ["/elsewhere"])
        XCTAssertFalse(WorktreeService.isBulkRemovable(guarded))
        XCTAssertFalse(guarded.canTrim)
    }
}
