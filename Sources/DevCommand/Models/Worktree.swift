import Foundation

/// One entry of `git worktree list --porcelain`.
struct WorktreeEntry: Equatable, Sendable {
    let path: String
    let head: String          // full commit hash; empty for a bare repository
    let branch: String?       // short name; nil when HEAD is detached
    var isLocked = false
    var isPrunable = false    // its folder is gone (`git worktree prune` tidies it up)
    var isBare = false
}

/// Why a worktree's work counts as already in the default branch.
enum MergeEvidence: Equatable, Sendable {
    case contained            // HEAD is reachable from the default branch
    case patchEquivalent      // rebased or cherry-picked: `git cherry` finds every change upstream
    case pullRequest(Int)     // squash-merged on GitHub: a merged PR's head is this worktree's HEAD
}

enum MergeState: Equatable, Sendable {
    case merged(MergeEvidence)
    /// `commits` aren't in the default branch. `prChecked` is false when GitHub couldn't be asked
    /// (not a GitHub remote, or gh missing or signed out), so a squash merge can't be ruled out.
    case unmerged(commits: Int, prChecked: Bool)
    /// Nothing to compare against: the repository has no default branch git could name.
    case unknown

    var isMerged: Bool { if case .merged = self { return true } else { return false } }
}

/// How the cleanup check sorts worktrees, in display order.
enum WorktreeGroup: CaseIterable {
    case safe          // merged and clean
    case unmerged      // has commits the default branch doesn't
    case uncommitted   // has uncommitted or untracked files

    var title: String {
        switch self {
        case .safe: return "Merged & clean"
        case .unmerged: return "Has unmerged commits"
        case .uncommitted: return "Has uncommitted changes"
        }
    }
}

/// A linked worktree and everything the cleanup check found out about it.
struct WorktreeStatus: Identifiable, Equatable, Sendable {
    let repoPath: String          // the repository's main checkout
    let defaultBranch: String?    // e.g. "main" or "master"
    let currentBranch: String?    // checked out in the main checkout
    var entry: WorktreeEntry
    let merge: MergeState
    let uncommitted: Int?         // `git status --porcelain` lines; nil when status couldn't be read
    let lastCommit: Date?
    let inUse: Bool               // a process (a shell, a Claude Code session…) is working inside it
    var bytes: Int64?             // nil until measured

    var pinned: Bool { StoragePins.contains(id) }
    var dependencies: Dependencies = .absent
    var protectedFiles = false
    var directoryID: UInt64?
    var modified: Date?
    var footprint: TreeFootprint? = nil
    var directoryKey: DirectoryKey? = nil
    var measurementFailed = false
    var id: String { entry.path }
    var name: String { (entry.path as NSString).lastPathComponent }
    var repoName: String { (repoPath as NSString).lastPathComponent }
    var group: WorktreeGroup { WorktreeService.group(merge: merge, uncommitted: uncommitted) }

    /// The branch to offer deleting along with the worktree: only merged work, never the default
    /// or the main checkout's branch.
    var deletableBranch: String? {
        guard merge.isMerged, let branch = entry.branch,
              WorktreeService.canDeleteBranch(branch, defaultBranch: defaultBranch, currentBranch: currentBranch)
        else { return nil }
        return branch
    }
}

/// A local branch that is merged into the default branch and has no worktree.
struct MergedBranch: Identifiable, Equatable, Sendable {
    let repoPath: String
    let name: String
    let defaultBranch: String
    let lastCommit: Date?

    var id: String { repoPath + "\u{0}" + name }
    var repoName: String { (repoPath as NSString).lastPathComponent }
}
