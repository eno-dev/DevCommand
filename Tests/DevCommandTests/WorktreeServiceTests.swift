import XCTest
@testable import DevCommand

final class WorktreeServiceTests: XCTestCase {
    // Example `git worktree list --porcelain` (git 2.54).
    private let porcelain = """
    worktree /Users/me/Dev/sample-shop
    HEAD aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    branch refs/heads/feat/catalog

    worktree /private/tmp/scratchpad/iphone/sample-shop
    HEAD bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    detached

    worktree /Users/me/dev/sample-shop/.claude/worktrees/feature-demo
    HEAD cccccccccccccccccccccccccccccccccccccccc
    branch refs/heads/fix/loading

    worktree /Users/me/dev/sample-shop/.claude/worktrees/old-one
    HEAD dddddddddddddddddddddddddddddddddddddddd
    branch refs/heads/claude/old-one
    locked reason: in use by a session
    prunable gitdir file points to non-existent location

    """

    func testParsesWorktreeList() {
        let entries = WorktreeService.parseWorktreeList(porcelain)
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries[0], WorktreeEntry(path: "/Users/me/Dev/sample-shop",
                                                 head: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                                                 branch: "feat/catalog"))
        XCTAssertNil(entries[1].branch, "a detached HEAD has no branch")
        XCTAssertEqual(entries[1].head, "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
        XCTAssertEqual(entries[2].branch, "fix/loading")
        XCTAssertFalse(entries[2].isLocked)
        XCTAssertTrue(entries[3].isLocked)
        XCTAssertTrue(entries[3].isPrunable)
    }

    func testParsesBareRepositoryEntry() {
        let entries = WorktreeService.parseWorktreeList("worktree /srv/app.git\nbare\n")
        XCTAssertEqual(entries, [WorktreeEntry(path: "/srv/app.git", head: "", branch: nil, isBare: true)])
        XCTAssertEqual(WorktreeService.parseWorktreeList(""), [])
    }

    func testDefaultBranchFromSymbolicRef() {
        XCTAssertEqual(WorktreeService.defaultBranch(fromSymbolicRef: "refs/remotes/origin/master\n"), "master")
        XCTAssertEqual(WorktreeService.defaultBranch(fromSymbolicRef: "refs/remotes/origin/main\n"), "main")
        XCTAssertNil(WorktreeService.defaultBranch(fromSymbolicRef: "refs/remotes/origin/"))
        XCTAssertNil(WorktreeService.defaultBranch(fromSymbolicRef: ""))
    }

    func testParsesLeftRightCounts() {
        XCTAssertEqual(WorktreeService.parseLeftRight("0\t0\n").map { [$0.0, $0.1] }, [0, 0])
        XCTAssertEqual(WorktreeService.parseLeftRight("3\t12\n").map { [$0.0, $0.1] }, [3, 12])
        XCTAssertNil(WorktreeService.parseLeftRight("fatal: ambiguous argument"))
    }

    // MARK: Merge state

    private let head = "dddddddddddddddddddddddddddddddddddddddd"

    func testNoCommitsAheadIsMerged() {
        XCTAssertEqual(WorktreeService.mergeState(ahead: 0, cherry: nil, pullRequests: nil, head: head),
                       .merged(.contained))
    }

    func testRebasedWorkIsMergedWhenCherryFindsEveryChange() {
        let cherry = "- 1111111111111111111111111111111111111111\n- 2222222222222222222222222222222222222222\n"
        XCTAssertEqual(WorktreeService.mergeState(ahead: 2, cherry: cherry, pullRequests: nil, head: head),
                       .merged(.patchEquivalent))
    }

    func testCherryPlusLinesAreUnmergedCommits() {
        let cherry = "- 1111111111111111111111111111111111111111\n+ 2222222222222222222222222222222222222222\n+ \(head)\n"
        XCTAssertEqual(WorktreeService.mergeState(ahead: 3, cherry: cherry, pullRequests: nil, head: head),
                       .unmerged(commits: 2, prChecked: false))
        XCTAssertEqual(WorktreeService.mergeState(ahead: 3, cherry: cherry, pullRequests: [], head: head),
                       .unmerged(commits: 2, prChecked: true))
    }

    func testFailedOrEmptyCherryIsNeverMerged() {
        XCTAssertEqual(WorktreeService.mergeState(ahead: 4, cherry: nil, pullRequests: nil, head: head),
                       .unmerged(commits: 4, prChecked: false))
        XCTAssertEqual(WorktreeService.mergeState(ahead: 4, cherry: "", pullRequests: nil, head: head),
                       .unmerged(commits: 4, prChecked: false))
    }

    func testSquashMergeNeedsAMergedPRWhoseHeadIsThisCommit() {
        let cherry = "+ \(head)\n"
        let squashed = [WorktreeService.PullRequestHead(number: 42, headRefOid: head.uppercased())]
        XCTAssertEqual(WorktreeService.mergeState(ahead: 1, cherry: cherry, pullRequests: squashed, head: head),
                       .merged(.pullRequest(42)))
        // Commits made after the PR merged are still unmerged work.
        let older = [WorktreeService.PullRequestHead(number: 41, headRefOid: "0123456789abcdef0123456789abcdef01234567")]
        XCTAssertEqual(WorktreeService.mergeState(ahead: 1, cherry: cherry, pullRequests: older, head: head),
                       .unmerged(commits: 1, prChecked: true))
    }

    func testParsesGhPullRequestJSON() {
        let json = #"[{"headRefOid":"abc123","number":7},{"headRefOid":"def456","number":9}]"#
        XCTAssertEqual(WorktreeService.parsePullRequests(json),
                       [.init(number: 7, headRefOid: "abc123"), .init(number: 9, headRefOid: "def456")])
        XCTAssertEqual(WorktreeService.parsePullRequests("[]"), [])
        // What gh prints for a remote that isn't on GitHub.
        XCTAssertNil(WorktreeService.parsePullRequests("none of the git remotes configured for this repository point to a known GitHub host."))
    }

    // MARK: Grouping

    func testGroups() {
        XCTAssertEqual(WorktreeService.group(merge: .merged(.contained), uncommitted: 0), .safe)
        XCTAssertEqual(WorktreeService.group(merge: .merged(.pullRequest(3)), uncommitted: 0), .safe)
        XCTAssertEqual(WorktreeService.group(merge: .unmerged(commits: 2, prChecked: true), uncommitted: 0), .unmerged)
        XCTAssertEqual(WorktreeService.group(merge: .unknown, uncommitted: 0), .unmerged)
        // Uncommitted files win over everything: they aren't in git at all.
        XCTAssertEqual(WorktreeService.group(merge: .merged(.contained), uncommitted: 3), .uncommitted)
        XCTAssertEqual(WorktreeService.group(merge: .unmerged(commits: 1, prChecked: false), uncommitted: 1), .uncommitted)
        // A status that couldn't be read is never clean.
        XCTAssertEqual(WorktreeService.group(merge: .merged(.contained), uncommitted: nil), .uncommitted)
    }

    func testOnlyMergedWorkOffersItsBranchForDeletion() {
        func status(_ merge: MergeState, branch: String?) -> WorktreeStatus {
            WorktreeStatus(repoPath: "/r", defaultBranch: "master", currentBranch: "feat/admin",
                           entry: WorktreeEntry(path: "/r/.claude/worktrees/x", head: head, branch: branch),
                           merge: merge, uncommitted: 0, lastCommit: nil, inUse: false)
        }
        XCTAssertEqual(status(.merged(.contained), branch: "claude/x").deletableBranch, "claude/x")
        XCTAssertNil(status(.unmerged(commits: 1, prChecked: true), branch: "claude/x").deletableBranch)
        XCTAssertNil(status(.merged(.contained), branch: nil).deletableBranch)
        XCTAssertNil(status(.merged(.contained), branch: "master").deletableBranch)
        XCTAssertNil(status(.merged(.contained), branch: "feat/admin").deletableBranch)
    }

    func testRemoveAllTakesOnlyMergedCleanWorktreesNothingIsUsing() {
        func status(_ merge: MergeState, uncommitted: Int? = 0, inUse: Bool = false, locked: Bool = false) -> WorktreeStatus {
            WorktreeStatus(repoPath: "/r", defaultBranch: "main", currentBranch: "main",
                           entry: WorktreeEntry(path: "/r/.claude/worktrees/x", head: head, branch: nil, isLocked: locked),
                           merge: merge, uncommitted: uncommitted, lastCommit: nil, inUse: inUse)
        }
        XCTAssertTrue(WorktreeService.isBulkRemovable(status(.merged(.contained))))
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.merged(.patchEquivalent))))
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.merged(.pullRequest(12)))))
        // Never anything unconfirmed or holding work.
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.unmerged(commits: 1, prChecked: false))))
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.unknown)))
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.merged(.contained), uncommitted: 2)))
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.merged(.contained), uncommitted: nil)))
        // Merged and clean, but a session is working there, or git would refuse it.
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.merged(.contained), inUse: true)))
        XCTAssertFalse(WorktreeService.isBulkRemovable(status(.merged(.contained), locked: true)))
    }

    func testPartialCherryEvidenceCannotProveMerge() {
        XCTAssertFalse(WorktreeService.mergeState(ahead: 2, cherry: "- 123", pullRequests: nil, head: head).isMerged)
    }

    func testMissingProcessInventoryProtectsWorktree() {
        XCTAssertTrue(WorktreeService.isInUse("/repo/wt", cwds: []))
    }

    func testStorageIsDiscoverable() {
        XCTAssertTrue(DeckSection.allCases.contains { $0.rawValue == "Storage" && !$0.isOptIn })
    }

    func testRemoveAllSummary() {
        XCTAssertNil(WorktreeScanner.bulkSummary(total: 3, removed: 3, changed: [], gone: 0, refused: [], branchesKept: 0))
        XCTAssertEqual(
            WorktreeScanner.bulkSummary(total: 6, removed: 2, changed: ["a", "b", "c", "d"], gone: 0, refused: [], branchesKept: 1),
            "Removed 2 of 6. Kept 4 that changed since the check (a, b, c and 1 more). git kept 1 branch it doesn't see as merged.")
        XCTAssertEqual(
            WorktreeScanner.bulkSummary(total: 3, removed: 1, changed: [], gone: 1, refused: ["x"], branchesKept: 0),
            "Removed 1 of 3. git refused 1 (x). 1 was already gone.")
    }

    func testNeverDeletesTheDefaultOrCurrentBranch() {
        XCTAssertTrue(WorktreeService.canDeleteBranch("claude/x", defaultBranch: "main", currentBranch: "main"))
        XCTAssertFalse(WorktreeService.canDeleteBranch("main", defaultBranch: "main", currentBranch: "feat/y"))
        XCTAssertFalse(WorktreeService.canDeleteBranch("feat/y", defaultBranch: "main", currentBranch: "feat/y"))
        XCTAssertFalse(WorktreeService.canDeleteBranch("", defaultBranch: "main", currentBranch: nil))
    }

    // MARK: Merged branches, lsof, du

    func testMergedBranchesSkipWorktreesDefaultAndCurrent() {
        // Real `for-each-ref --merged` output shape: branch, worktree path (empty if none), commit time.
        let output = """
        chore/tools\t\t1772107623
        claude/feature-demo\t\t1787421199
        claude/checkout-demo\t/Users/me/dev/sample-shop/.claude/worktrees/checkout-demo\t1792477957
        master\t\t1792735577
        feat/catalog\t\t1792735578
        """
        let branches = WorktreeService.parseMergedBranches(output, repoPath: "/Users/me/Dev/sample-shop",
                                                           defaultBranch: "master", currentBranch: "feat/catalog")
        XCTAssertEqual(branches.map(\.name), ["chore/tools", "claude/feature-demo"])
        XCTAssertEqual(branches[0].lastCommit, Date(timeIntervalSince1970: 1772107623))
        XCTAssertEqual(branches[0].defaultBranch, "master")
    }

    func testInUseMatchesFolderAndSubfoldersIgnoringCase() {
        let lsof = "p123\nfcwd\nn/Users/me/Dev/sample-shop/.claude/worktrees/example-one/apps/web\np456\nfcwd\nn/Users/me/Dev\n"
        let cwds = WorktreeService.parseLsofPaths(lsof)
        XCTAssertEqual(cwds, ["/Users/me/Dev/sample-shop/.claude/worktrees/example-one/apps/web", "/Users/me/Dev"])
        // git spells the folder `dev`, lsof `Dev`: same folder on a case-insensitive disk.
        XCTAssertTrue(WorktreeService.isInUse("/Users/me/dev/sample-shop/.claude/worktrees/example-one", cwds: cwds))
        XCTAssertFalse(WorktreeService.isInUse("/Users/me/dev/sample-shop/.claude/worktrees/example", cwds: cwds),
                       "a name prefix isn't the same folder")
        XCTAssertFalse(WorktreeService.isInUse("/Users/me/dev/sample-shop/.claude/worktrees/other", cwds: cwds))
    }

    func testParsesDiskUsage() {
        XCTAssertEqual(WorktreeService.parseDiskUsage("9437184\t/Users/me/Dev/app/.claude/worktrees/x\n"), 9_663_676_416)
        XCTAssertNil(WorktreeService.parseDiskUsage(""))
    }

    // MARK: Finding repositories

    func testFindsNestedRepositoriesButNotInsideReposOrHiddenFolders() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worktree-scan-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: root) }
        func mkdir(_ path: String) throws {
            try FileManager.default.createDirectory(atPath: "\(root)/\(path)", withIntermediateDirectories: true)
        }
        try mkdir("app/.git")
        try mkdir("app/packages/inner/.git")            // inside a repo: not scanned
        try mkdir("client/codebase/frontend/.git")      // nested three deep
        try mkdir("client/codebase/frontend-wt")        // a linked worktree has a .git file
        FileManager.default.createFile(atPath: "\(root)/client/codebase/frontend-wt/.git", contents: Data("gitdir: x".utf8))
        try mkdir(".hidden/repo/.git")
        try mkdir("site/node_modules/pkg/.git")
        try mkdir("a/b/c/d/e/.git")                     // deeper than maxDepth

        let found = WorktreeService.findRepositories(in: [root], maxDepth: 4).map { $0.replacingOccurrences(of: root + "/", with: "") }
        XCTAssertEqual(found, ["app", "client/codebase/frontend"])
    }
}
