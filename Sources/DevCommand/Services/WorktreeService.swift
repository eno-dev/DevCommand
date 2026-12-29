import Foundation

/// Finds git worktrees under the dev folders and works out which ones are done with: their work
/// is already in the repository's default branch and they hold no uncommitted files. Cleanup
/// only ever runs `git worktree remove` and `git branch -d`, never with `--force`, so git itself
/// refuses anything that would lose work.
enum WorktreeService {
    /// Homebrew's git first: a worktree made by a newer git can carry repository extensions that
    /// an older git refuses to read.
    static let git = firstExecutable(["/opt/homebrew/bin/git", "/usr/local/bin/git"]) ?? "/usr/bin/git"
    static let gh = firstExecutable(["/opt/homebrew/bin/gh", "/usr/local/bin/gh"])

    /// What one repository contributes to the scan, before each worktree is inspected.
    struct Repository: Sendable {
        let path: String
        let defaultBranch: String?
        let base: String?             // full ref the work is compared against
        let currentBranch: String?    // checked out in the main checkout
        let onGitHub: Bool
        let worktrees: [WorktreeEntry]
        let mergedBranches: [MergedBranch]
        let missing: [String]
        var incomplete = false
    }

    struct PullRequestHead: Decodable, Equatable {
        let number: Int
        let headRefOid: String
    }

    // MARK: Finding repositories

    /// Folders under these that never hold a repository worth scanning, and can be huge.
    private static let skippedFolders: Set<String> = ["node_modules", "Pods", "build", "DerivedData", "dist", "vendor"]

    /// Main checkouts (folders holding a `.git` directory) under `roots`, at most `maxDepth` levels
    /// down, so nested ones like `~/Dev/client/codebase/app` are found. Doesn't look inside a
    /// repository or a hidden folder: linked worktrees (a `.git` *file*) come from their
    /// repository's `git worktree list` instead.
    static func findRepositories(in roots: [String], maxDepth: Int = 4, fm: FileManager = .default) -> [String] {
        var found: [String] = []
        var seen = Set<DirectoryKey>()

        func visit(_ dir: String, depth: Int) {
            guard let key = DirectoryKey(dir), seen.insert(key).inserted else { return }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: (dir as NSString).appendingPathComponent(".git"), isDirectory: &isDir) {
                if isDir.boolValue, DirectoryKey(dir + "/.git") != nil { found.append(dir) }
                return
            }
            guard depth < maxDepth, let entries = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for entry in entries.sorted() where !entry.hasPrefix(".") && !skippedFolders.contains(entry) {
                let path = (dir as NSString).appendingPathComponent(entry)
                guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
                visit(path, depth: depth + 1)
            }
        }

        for root in roots { visit(root, depth: 0) }
        return found
    }

    // MARK: Inspecting

    /// The repository's default branch, the ref to compare against, and its linked worktrees.
    static func repository(at path: String) async -> Repository {
        let list = await run(["worktree", "list", "--porcelain", "-z"], in: path)
        let entries = list.ok ? parseWorktreeList(list.stdout) : []
        let mainKey = DirectoryKey(path)
        let validMain = mainKey != nil && mainKey == entries.first.flatMap { DirectoryKey($0.path) }
            && DirectoryKey(path + "/.git") != nil
        let currentBranch = entries.first?.branch
        // The first entry is the main checkout, which is never offered for removal.
        let linked = entries.dropFirst().filter {
            !$0.isBare && !$0.isPrunable && $0.path.caseInsensitiveCompare(path) != .orderedSame
        }

        let defaultBranch = await defaultBranch(in: path)
        var base: String?
        if let defaultBranch { base = await baseRef(for: defaultBranch, in: path) }
        var merged: [MergedBranch] = []
        if let defaultBranch, let base {
            let refs = await run(["for-each-ref", "--merged=\(base)",
                                  "--format=%(refname:short)%09%(worktreepath)%09%(committerdate:unix)",
                                  "refs/heads/"], in: path)
            if refs.ok {
                merged = parseMergedBranches(refs.stdout, repoPath: path, defaultBranch: defaultBranch,
                                             currentBranch: currentBranch)
            }
        }
        return Repository(path: path, defaultBranch: defaultBranch, base: base, currentBranch: currentBranch,
                          onGitHub: GitService.info(forRepoAt: path)?.webURL?.host == "github.com",
                          worktrees: Array(linked), mergedBranches: merged,
                          missing: entries.dropFirst().filter(\.isPrunable).map(\.path),
                          incomplete: !validMain || !list.stderr.isEmpty)
    }

    // The LFS driver is explicitly disabled for every invocation below. Any
    // other configured driver could invoke a program during a status check.
    private static func hasSafeFilters(in path: String) async -> Bool {
        let result = await run(["config", "--null", "--name-only", "--get-regexp",
                                "^filter\\..*\\.(clean|process|smudge)$"], in: path)
        // The three overrides also appear in this query, so empty is an error.
        let filters = Set(result.stdout.split(separator: "\0"))
        return result.ok && result.stderr.isEmpty && filters == ["filter.lfs.clean", "filter.lfs.process", "filter.lfs.smudge"]
    }

    // A copied .git pointer can name another linked checkout in this very
    // repository, including one at the same commit. Check Git's reverse link.
    private static func registeredCheckout(in admin: String) -> DirectoryKey? {
        let directory = URL(fileURLWithPath: admin, isDirectory: true)
        let pointer = directory.appendingPathComponent("gitdir")
        guard let info = try? FileManager.default.attributesOfItem(atPath: pointer.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let length = info[.size] as? NSNumber, length.intValue <= Int(PATH_MAX) + 1,
              let contents = try? String(contentsOf: pointer, encoding: .utf8) else { return nil }
        let marker = URL(fileURLWithPath: contents.trimmingCharacters(in: .newlines), relativeTo: directory)
            .standardizedFileURL
        guard marker.lastPathComponent == ".git" else { return nil }
        return DirectoryKey(marker.deletingLastPathComponent().path)
    }

    private static func verifiedDirectory(of entry: WorktreeEntry, in repo: Repository) async -> DirectoryKey? {
        guard !repo.incomplete, !entry.isBare, !entry.isPrunable,
              StorageSafety.realDirectory(entry.path), let key = DirectoryKey(entry.path),
              key != DirectoryKey(repo.path), let common = DirectoryKey(repo.path + "/.git"),
              (try? FileManager.default.attributesOfItem(atPath: entry.path + "/.git")[.type] as? FileAttributeType) == .typeRegular
        else { return nil }
        // Verify both ends of the link before using this checkout's index.
        let result = await run(["rev-parse", "--path-format=absolute", "--git-common-dir",
                                "--absolute-git-dir", "--show-toplevel", "--verify", "HEAD"], in: entry.path)
        let lines = result.stdout.split(separator: "\n").map(String.init)
        guard result.ok, result.stderr.isEmpty, lines.count == 4, common == DirectoryKey(lines[0]),
              StorageSafety.realDirectory(lines[1]),
              let links = DirectoryKey(lines[0] + "/worktrees"),
              links == DirectoryKey((lines[1] as NSString).deletingLastPathComponent),
              key == registeredCheckout(in: lines[1]), key == DirectoryKey(lines[2]), lines[3] == entry.head,
              await hasSafeFilters(in: entry.path), key == DirectoryKey(entry.path) else { return nil }
        return key
    }

    /// Everything about one worktree except its size, which is measured separately (it's slow).
    static func status(of entry: WorktreeEntry, in repo: Repository, busyPaths: [String],
                       verifyGitHub: Bool = false) async -> WorktreeStatus {
        let busy = isInUse(entry.path, cwds: busyPaths)
        guard let key = await verifiedDirectory(of: entry, in: repo) else {
            return WorktreeStatus(repoPath: repo.path, defaultBranch: repo.defaultBranch,
                                  currentBranch: repo.currentBranch, entry: entry, merge: .unknown,
                                  uncommitted: nil, lastCommit: nil, inUse: busy, bytes: nil,
                                  dependencies: .unknown, protectedFiles: true, directoryKey: DirectoryKey(entry.path))
        }
        let status = await run(["status", "--porcelain", "-z", "--untracked-files=normal",
                                "--ignore-submodules=all", "--ignored=matching"], in: entry.path)
        let files = status.stdout.split(separator: "\0")
        let flags = await run(["ls-files", "-v", "-z", "--stage"], in: entry.path)
        let hiddenChanges = flags.stdout.split(separator: "\0").contains {
            $0.first == "S" || $0.first?.isLowercase == true || $0.hasPrefix("H 160000 ")
        }
        let dependencies = await StorageSafety.inspect(entry.path)
        let uncommitted = status.ok ? files.filter { !$0.hasPrefix("!! ") }.count : nil
        let date = await run(["log", "-1", "--format=%ct", entry.head], in: repo.path)
        let lastCommit = TimeInterval(date.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            .map { Date(timeIntervalSince1970: $0) }
        let merge = await mergeState(of: entry, in: repo, verifyGitHub: verifyGitHub)
        let protected = !status.ok || !status.stderr.isEmpty || !flags.ok || !flags.stderr.isEmpty || hiddenChanges
            || !StorageSafety.realDirectory(entry.path) || key != DirectoryKey(entry.path)
            || files.contains { $0.hasPrefix("!! ") && ($0 != "!! node_modules/" || dependencies == .absent) }

        return WorktreeStatus(repoPath: repo.path, defaultBranch: repo.defaultBranch,
                              currentBranch: repo.currentBranch, entry: entry,
                              merge: merge, uncommitted: uncommitted, lastCommit: lastCommit, inUse: busy, bytes: nil,
                              dependencies: dependencies, protectedFiles: protected,
                              directoryID: StorageSafety.identity(entry.path),
                              modified: (try? FileManager.default.attributesOfItem(atPath: entry.path)[.modificationDate]) as? Date,
                              directoryKey: key)
    }

    /// The worktree as it is right now, or nil when it's gone. Removal re-checks first, so a commit
    /// or a file added since the scan is never lost to a stale result.
    static func recheck(_ worktree: WorktreeStatus, busyPaths: [String]) async -> WorktreeStatus? {
        guard !worktree.measurementFailed, let key = worktree.directoryKey,
              StorageSafety.realDirectory(worktree.id), key == DirectoryKey(worktree.id) else { return nil }
        let repo = await repository(at: worktree.repoPath)
        guard !repo.incomplete, let entry = repo.worktrees.first(where: { $0.path == worktree.id }) else { return nil }
        var fresh = await status(of: entry, in: repo, busyPaths: busyPaths)
        guard key == fresh.directoryKey, key == DirectoryKey(worktree.id) else { return nil }
        fresh.bytes = worktree.bytes
        fresh.footprint = worktree.footprint
        return fresh
    }

    private static func mergeState(of entry: WorktreeEntry, in repo: Repository, verifyGitHub: Bool) async -> MergeState {
        guard let base = repo.base, !entry.head.isEmpty else { return .unknown }
        let count = await run(["rev-list", "--count", "\(base)..\(entry.head)"], in: repo.path)
        guard count.ok, let ahead = Int(count.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .unknown
        }
        guard ahead > 0 else { return .merged(.contained) }

        let cherry = await run(["cherry", base, entry.head], in: repo.path)
        let state = mergeState(ahead: ahead, cherry: cherry.ok ? cherry.stdout : nil,
                               pullRequests: nil, head: entry.head)
        // Only a squash merge is left to check, and only GitHub can confirm one.
        guard verifyGitHub, !state.isMerged, repo.onGitHub, let branch = entry.branch,
              let target = repo.defaultBranch, let prs = await mergedPullRequests(branch: branch, target: target, in: repo.path) else { return state }
        return mergeState(ahead: ahead, cherry: cherry.ok ? cherry.stdout : nil, pullRequests: prs, head: entry.head)
    }

    /// The merged pull requests whose head branch is `branch`; nil when gh is missing, signed out
    /// or offline.
    private static func mergedPullRequests(branch: String, target: String, in repo: String) async -> [PullRequestHead]? {
        guard let gh else { return nil }
        let result = await Shell.run(gh, ["pr", "list", "--state", "merged", "--head", branch, "--base", target,
                                          "--json", "number,headRefOid", "--limit", "20"],
                                     cwd: repo, extraEnv: ["GH_PROMPT_DISABLED": "1"], timeout: 20)
        return result.ok ? parsePullRequests(result.stdout) : nil
    }

    /// The name of the default branch: what `origin/HEAD` points at, else a local or remote
    /// `main` or `master`.
    private static func defaultBranch(in repo: String) async -> String? {
        let symbolic = await run(["symbolic-ref", "refs/remotes/origin/HEAD"], in: repo)
        if symbolic.ok, let name = defaultBranch(fromSymbolicRef: symbolic.stdout) { return name }
        for name in ["main", "master"] {
            if await refExists("refs/heads/\(name)", in: repo) { return name }
            if await refExists("refs/remotes/origin/\(name)", in: repo) { return name }
        }
        return nil
    }

    /// Whichever of the local default branch and `origin/<default>` is further ahead, so work
    /// merged locally but not pushed, or merged on the remote but not pulled, both count.
    private static func baseRef(for branch: String, in repo: String) async -> String? {
        let local = "refs/heads/\(branch)", remote = "refs/remotes/origin/\(branch)"
        let counts = await run(["rev-list", "--left-right", "--count", "\(local)...\(remote)"], in: repo)
        if counts.ok, let (localAhead, remoteAhead) = parseLeftRight(counts.stdout) {
            guard localAhead == 0 || remoteAhead == 0 else { return nil }
            return remoteAhead > localAhead ? remote : local
        }
        if await refExists(remote, in: repo) { return remote }
        if await refExists(local, in: repo) { return local }
        return nil
    }

    private static func refExists(_ ref: String, in repo: String) async -> Bool {
        await run(["rev-parse", "--verify", "--quiet", ref], in: repo).ok
    }

    /// Current user’s working directories and open files. Fail closed on missing data.
    static func pathsInUse() async -> [String] {
        let result = await Shell.run("/usr/sbin/lsof", ["-nP", "-u", String(getuid()), "-Fn"], timeout: 25)
        guard result.ok, result.stderr.isEmpty else { return [] }
        return Array(Set(parseLsofPaths(result.stdout)))
    }

    /// Size on disk in bytes (`du -sk`). It walks every file, so a native-built worktree takes a
    /// few seconds. `du` exits non-zero over an unreadable file but still prints the total.
    static func diskUsage(of path: String) async -> Int64? {
        let result = await Shell.run("/usr/bin/du", ["-skx", path], timeout: 300)
        return result.ok && result.stderr.isEmpty ? parseDiskUsage(result.stdout) : nil
    }

    // MARK: Cleanup

    /// `git worktree remove` without `--force`: git refuses a worktree with modified or
    /// untracked files, or a locked one. Deleting a big build tree takes a while.
    static func remove(_ worktree: WorktreeStatus) async -> ShellResult {
        guard isBulkRemovable(worktree), let inode = worktree.directoryID, let key = worktree.directoryKey,
              worktree.entry.path.caseInsensitiveCompare(worktree.repoPath) != .orderedSame,
              key == DirectoryKey(worktree.id), inode == StorageSafety.identity(worktree.id),
              let size = worktree.bytes, await diskUsage(of: worktree.id) == size,
              let fresh = await recheck(worktree, busyPaths: pathsInUse()), fresh.entry == worktree.entry,
              fresh.directoryID == inode, isBulkRemovable(fresh),
              !isInUse(worktree.id, cwds: await pathsInUse()), !worktree.pinned,
              await hasSafeFilters(in: worktree.id), StorageSafety.realDirectory(worktree.id),
              key == DirectoryKey(worktree.id) else {
            return ShellResult(stdout: "", stderr: "Worktree changed, is active or could not be verified", exitCode: -1)
        }
        return await run(["worktree", "remove", "--", worktree.entry.path], in: worktree.repoPath, timeout: 600)
    }

    /// `git branch -d`: git refuses a branch that isn't merged.
    static func deleteBranch(_ name: String, in repo: String, defaultBranch: String?, currentBranch: String?) async -> ShellResult {
        guard canDeleteBranch(name, defaultBranch: defaultBranch, currentBranch: currentBranch) else {
            return ShellResult(stdout: "", stderr: "\(name) is the default or current branch", exitCode: -1)
        }
        let current = await repository(at: repo)
        guard !current.incomplete, current.mergedBranches.contains(where: { $0.name == name }) else {
            return ShellResult(stdout: "", stderr: "Branch changed or is no longer merged", exitCode: -1)
        }
        return await run(["branch", "-d", "--", name], in: repo)
    }

    static func run(_ arguments: [String], in directory: String, timeout: TimeInterval = 30) async -> ShellResult {
        await Shell.run(git, ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                              "-c", "core.untrackedCache=false", "-c", "submodule.recurse=false",
                              "-c", "filter.lfs.process=", "-c", "filter.lfs.clean=",
                              "-c", "filter.lfs.smudge=", "-c", "filter.lfs.required=false"] + arguments,
                        cwd: directory, extraEnv: ["GIT_TERMINAL_PROMPT":"0", "GIT_NO_LAZY_FETCH":"1",
                                                   "GIT_ALLOW_PROTOCOL":"", "GIT_NO_REPLACE_OBJECTS":"1"],
                        timeout: timeout)
    }

    private static func firstExecutable(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: Pure parsing and rules (unit-tested)

    static func parseWorktreeList(_ output: String) -> [WorktreeEntry] {
        let separator: Character = output.contains("\0") ? "\0" : "\n"
        return output.components(separatedBy: String(repeating: separator, count: 2)).compactMap { block in
            var path: String?, head = "", branch: String?
            var locked = false, prunable = false, bare = false
            for line in block.split(separator: separator).map(String.init) {
                if line.hasPrefix("worktree ") { path = String(line.dropFirst("worktree ".count)) }
                else if line.hasPrefix("HEAD ") { head = String(line.dropFirst("HEAD ".count)) }
                else if line.hasPrefix("branch ") {
                    let ref = String(line.dropFirst("branch ".count))
                    branch = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
                }
                else if line == "locked" || line.hasPrefix("locked ") { locked = true }
                else if line == "prunable" || line.hasPrefix("prunable ") { prunable = true }
                else if line == "bare" { bare = true }
            }
            guard let path, !path.isEmpty else { return nil }
            return WorktreeEntry(path: path, head: head, branch: branch,
                                 isLocked: locked, isPrunable: prunable, isBare: bare)
        }
    }

    /// `refs/remotes/origin/master` -> `master`.
    static func defaultBranch(fromSymbolicRef output: String) -> String? {
        let ref = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "refs/remotes/origin/"
        guard ref.hasPrefix(prefix), ref.count > prefix.count else { return nil }
        return String(ref.dropFirst(prefix.count))
    }

    /// `git rev-list --left-right --count a...b` prints "<only in a>\t<only in b>".
    static func parseLeftRight(_ output: String) -> (Int, Int)? {
        let parts = output.split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, let left = Int(parts[0]), let right = Int(parts[1]) else { return nil }
        return (left, right)
    }

    /// Decide whether a worktree's work is in the default branch.
    /// - ahead: `git rev-list --count <base>..HEAD`
    /// - cherry: `git cherry <base> HEAD` (`+` = change not upstream, `-` = an equivalent change
    ///   is upstream); nil when it failed
    /// - pullRequests: merged PRs for the branch; nil when GitHub couldn't be asked
    static func mergeState(ahead: Int, cherry: String?, pullRequests: [PullRequestHead]?, head: String) -> MergeState {
        guard ahead > 0 else { return .merged(.contained) }
        let marks = (cherry ?? "").split(separator: "\n").compactMap(\.first).filter { $0 == "+" || $0 == "-" }
        let notUpstream = marks.filter { $0 == "+" }.count
        // An empty list for a branch with commits means cherry told us nothing: don't call it merged.
        if marks.count == ahead, notUpstream == 0 { return .merged(.patchEquivalent) }
        if let pr = pullRequests?.first(where: { $0.headRefOid.caseInsensitiveCompare(head) == .orderedSame }) {
            return .merged(.pullRequest(pr.number))
        }
        return .unmerged(commits: marks.isEmpty ? ahead : notUpstream, prChecked: pullRequests != nil)
    }

    /// `gh pr list --json number,headRefOid` output; nil when it isn't that.
    static func parsePullRequests(_ json: String) -> [PullRequestHead]? {
        try? JSONDecoder().decode([PullRequestHead].self, from: Data(json.utf8))
    }

    /// Uncommitted files trump everything (they aren't in git at all); then merged and clean is
    /// safe, and anything else has commits the default branch doesn't. A status that couldn't be
    /// read (nil) never counts as clean.
    static func group(merge: MergeState, uncommitted: Int?) -> WorktreeGroup {
        if uncommitted != 0 { return .uncommitted }
        return merge.isMerged ? .safe : .unmerged
    }

    /// Whether "Remove All" takes this worktree: merged and clean, with nothing working in it. One
    /// a terminal or Claude Code session is using is left for a deliberate one-at-a-time removal,
    /// and a locked one is left out because git refuses it anyway.
    static func isBulkRemovable(_ worktree: WorktreeStatus) -> Bool {
        !worktree.measurementFailed && !worktree.entry.isBare && !worktree.entry.isPrunable && !worktree.pinned
            && worktree.merge == .merged(.contained) && worktree.uncommitted == 0 && !worktree.inUse
            && !worktree.entry.isLocked && !worktree.protectedFiles && worktree.dependencies == .absent
    }

    static func canDeleteBranch(_ name: String, defaultBranch: String?, currentBranch: String?) -> Bool {
        !name.isEmpty && name != defaultBranch && name != currentBranch
    }

    /// `for-each-ref --merged` lines of "<branch>\t<worktree path>\t<commit time>": keeps the
    /// branches no worktree has checked out, minus the default and the main checkout's branch.
    static func parseMergedBranches(_ output: String, repoPath: String, defaultBranch: String,
                                    currentBranch: String?) -> [MergedBranch] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 3, fields[1].isEmpty,
                  canDeleteBranch(fields[0], defaultBranch: defaultBranch, currentBranch: currentBranch)
            else { return nil }
            return MergedBranch(repoPath: repoPath, name: fields[0], defaultBranch: defaultBranch,
                                lastCommit: TimeInterval(fields[2]).map { Date(timeIntervalSince1970: $0) })
        }
    }

    /// `lsof -Fn` prints one "n<path>" line per open file (here, per working directory).
    static func parseLsofPaths(_ output: String) -> [String] {
        output.split(separator: "\n").filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
    }

    /// Whether any working directory is `path` or inside it. Case-insensitive, like the disk:
    /// git may report `~/dev/…` for a folder lsof calls `~/Dev/…`.
    static func isInUse(_ path: String, cwds: [String]) -> Bool {
        guard !cwds.isEmpty else { return true }
        let folder = path.lowercased()
        return cwds.contains { cwd in
            let dir = cwd.lowercased()
            return dir == folder || dir.hasPrefix(folder + "/")
        }
    }

    /// `du -sk` prints "<kilobytes>\t<path>".
    static func parseDiskUsage(_ output: String) -> Int64? {
        output.split(separator: "\n").last
            .flatMap { $0.split(separator: "\t").first }
            .flatMap { Int64($0) }
            .map { $0 * 1024 }
    }
}
