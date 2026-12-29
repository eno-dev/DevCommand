import XCTest
@testable import DevCommand

final class InventoryTests: XCTestCase {
    private func fixture() throws -> String {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root.path.hasPrefix("/var/") ? "/private" + root.path : root.path
    }

    func testOnlyDedicatedBuildOutputsAreAllowlisted() throws {
        let home = try fixture()
        let derived = home + "/Library/Developer/Xcode/DerivedData"
        let claude = home + "/Library/Application Support/Claude/simulator-builds/abc123/DerivedData"
        for parent in [derived, claude] {
            for part in ["Build","Logs","ModuleCache.noindex"] {
                try FileManager.default.createDirectory(atPath: parent + "/" + part, withIntermediateDirectories: true)
            }
            XCTAssertFalse(StorageSafety.allowedCache(parent, home: home))
            XCTAssertFalse(StorageSafety.allowedCache(parent + "/Logs", home: home))
        }
        XCTAssertTrue(StorageSafety.allowedCache(derived + "/ModuleCache.noindex", home: home))
        XCTAssertTrue(StorageSafety.allowedCache(claude + "/Build", home: home))
        XCTAssertFalse(StorageSafety.allowedCache(derived + "/Build", home: home))
    }

    func testRepositoryDiscoveryDoesNotCrossLinks() throws {
        let root = try fixture()
        let fm = FileManager.default
        try fm.createDirectory(atPath: root + "/outside/.git", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/dev", withIntermediateDirectories: false)
        try fm.createSymbolicLink(atPath: root + "/dev/alias", withDestinationPath: root + "/outside")
        XCTAssertEqual(WorktreeService.findRepositories(in: [root + "/dev"]), [])
    }

    func testRejectsConflictingInstallMetadata() throws {
        let root = try fixture()
        try FileManager.default.createDirectory(atPath: root + "/node_modules", withIntermediateDirectories: false)
        for (name,data) in [("package.json","{}"),("package-lock.json",#"{"packages":{"node_modules/one":{"version":"1.0.0"}}}"#),
                            ("node_modules/.package-lock.json",#"{"packages":{"node_modules/one":{"version":"2.0.0"}}}"#)] {
            try Data(data.utf8).write(to: URL(fileURLWithPath: root + "/" + name))
        }
        XCTAssertNil(StorageSafety.fingerprint(root))
    }

    func testWorktreeListPreservesLiteralNewlines() {
        let entries = WorktreeService.parseWorktreeList("worktree /repo\0HEAD 123\0\0worktree /a\nlocked\0HEAD 234\0\0")
        XCTAssertEqual(entries.map(\.path), ["/repo","/a\nlocked"])
    }
}

extension InventoryTests {
    func testIncompleteSizesCannotInflateTotalsOrProduceSuggestions() {
        let row = WorktreeStatus(repoPath: "/repo", defaultBranch: "main", currentBranch: "main",
            entry: WorktreeEntry(path: "/other", head: "123", branch: "test"), merge: .merged(.contained),
            uncommitted: 0, lastCommit: nil, inUse: false, bytes: nil,
            dependencies: .local(bytes: 100, identity: 1, fingerprint: "abc"))
        let items = [ToolsService.CacheUsage(name: "History", path: "/logs", bytes: 4096, blocked: "Protected")]
        XCTAssertEqual(CommandCenter.breakdown([row], caches: items), [0, 0, 4096])
        XCTAssertTrue(CommandCenter.hints([row], caches: items).isEmpty)
        let totals = ReviewTotals([row], caches: items)
        XCTAssertEqual(totals.incomplete, 1)
        XCTAssertEqual(totals.reviewable, 0)
        XCTAssertEqual(totals.protected, 4096)
    }

    func testCountNestedRootsOnlyOnceAndRejectIncompleteDu() {
        let output = "40\t/a/node_modules\n35\t/a/node_modules/x/node_modules\n15\t/a/web/node_modules\n10\t/a/ios/Pods\n5\t/a/ios/Pods/build\n20\t/a/build\n100\t/a\n"
        XCTAssertEqual(TreeFootprint.parse(output, root: "/a"), TreeFootprint(total: 102400, nested: 15360, pods: 10240, builds: 20480))
        XCTAssertNil(TreeFootprint.parse(output + "bad record\n", root: "/a"))
        XCTAssertNil(TreeFootprint.parse(output + "10\t/a\n", root: "/a"))
    }

    func testPreviewExcludesBusyAndProtectedDirectories() async throws {
        let home = try fixture()
        let derived = home + "/" + StorageInventory.xcode + "/Project-" + String(repeating: "a", count: 28)
        for path in [derived + "/Logs", derived + "/Build", home + "/.codex/sessions", home + "/.npm/_cacache"] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 4096).write(to: URL(fileURLWithPath: path + "/data"))
        }
        let scan = await StorageInventory.scan(home: home, busy: [derived + "/Build/app"])
        XCTAssertEqual(scan.items.count, 4)
        XCTAssertEqual(CommandCenter.hints([], caches: scan.items).map(\.title), ["npm"])
        XCTAssertTrue(scan.skipped.isEmpty)
    }
}

extension InventoryTests {
    func testOverlappingCheckoutPlanProtectsParent() throws {
        let root = try fixture()
        let nested = root + "/child"
        try FileManager.default.createDirectory(atPath: nested, withIntermediateDirectories: true)
        for path in [root, nested] {
            try Data("gitdir: /fixture".utf8).write(to: URL(fileURLWithPath: path + "/.git"))
        }
        let entries = [nested, root, root, root + "/missing"].map { WorktreeEntry(path: $0, head: "test", branch: "sandbox") }
        let repo = WorktreeService.Repository(path: "/repo", defaultBranch: nil, base: nil, currentBranch: nil, onGitHub: false,
                                              worktrees: entries, mergedBranches: [], missing: [])
        let plan = CheckoutPlan([repo])
        XCTAssertEqual(plan.jobs.map(\.entry.path), [root])
        XCTAssertEqual(plan.skipped, 1)
        XCTAssertEqual(plan.duplicates, 2)
        XCTAssertTrue(plan.protected.contains(root))
    }

    func testRealDuSeparatesIncludedNestedBuildsAndPods() async throws {
        let root = try fixture()
        for name in ["node_modules/one/node_modules", "ios/Pods/build", "app/web/node_modules", "ios/build"] {
            let dir = root + "/" + name
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try Data(repeating: 42, count: 16384).write(to: URL(fileURLWithPath: dir + "/test"))
        }
        let footprint = await TreeFootprint.measure(root)
        let measured = try XCTUnwrap(footprint)
        XCTAssertGreaterThan(measured.nested, 0)
        XCTAssertGreaterThan(measured.pods, 0)
        XCTAssertGreaterThan(measured.builds, 0)
        XCTAssertGreaterThan(measured.total, measured.nested + measured.pods + measured.builds)
    }

    func testMatchingDependenciesRequireSameProjectAndFingerprint() {
        func item(_ index: Int, repo: String = "/repo", hash: String? = "abc") -> WorktreeStatus {
            WorktreeStatus(repoPath: repo, defaultBranch: "main", currentBranch: "main",
                entry: WorktreeEntry(path: "/checkout-\(index)", head: "123", branch: "test"),
                merge: .merged(.contained), uncommitted: 0, lastCommit: nil, inUse: true, bytes: 200,
                dependencies: .local(bytes: 100, identity: UInt64(index), fingerprint: hash))
        }
        let rows = [item(0), item(1), item(2, hash: "def"), item(3, repo: "/unrelated"), item(4, hash: nil)]
        XCTAssertEqual(CommandCenter.repeatedInstalls(rows), [.init(repo: "/repo", count: 2, bytes: 200)])
        XCTAssertTrue(CommandCenter.hints(rows, caches: []).isEmpty)
        XCTAssertEqual(ToolsService.formatBytes(0), "0 B")
    }
}
