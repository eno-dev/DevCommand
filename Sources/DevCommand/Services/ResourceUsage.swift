import Foundation

struct ProcessReading: Identifiable, Equatable {
    let id: Int
    let name: String
    let cpu: Double
    let memory: Int64
}

struct ProcessGroup {
    let name: String
    let items: [ProcessReading]
    var cpu: Double { items.reduce(0) { $0 + $1.cpu } }
    var memory: Int64 { items.reduce(0) { $0 + $1.memory } }
}

extension ProjectLoad {
    var agentSummary: String {
        let grouped = Dictionary(grouping: agents, by: { $0 })
        return grouped.keys.sorted().map { name in
            let count = grouped[name]?.count ?? 0
            return count > 1 ? "\(name) ×\(count)" : name
        }.joined(separator: " · ")
    }

    var processGroups: [ProcessGroup] {
        Dictionary(grouping: processes, by: \.name).map { name, items in
            ProcessGroup(name: name, items: items.sorted { $0.cpu > $1.cpu })
        }.sorted { $0.cpu == $1.cpu ? $0.name < $1.name : $0.cpu > $1.cpu }
    }
}

/// Infer conventional agent paths from the working directories of active processes,
/// independent of the more expensive Storage scan.
struct ResourceLocation: Equatable {
    let title: String
    let checkoutPath: String
    let context: String?
    let branch: String?

    private static let claude = "/.claude/worktrees/"
    private static let codex = NSHomeDirectory() + "/.codex/worktrees/"

    static func checkout(_ path: String, knownRepos: Set<String>, knownRoot: String?) -> String? {
        if let range = path.range(of: claude), let knownRoot,
           let folder = path[range.upperBound...].split(separator: "/").first {
            let root = String(path[..<range.upperBound]) + folder
            return root.count > knownRoot.count ? root : nil
        }
        if path.hasPrefix(codex) {
            let parts = path.dropFirst(codex.count).split(separator: "/")
            guard parts.count >= 2, knownRepos.contains(String(parts[1])) else { return nil }
            let root = codex + parts.prefix(2).joined(separator: "/")
            return root.count > (knownRoot?.count ?? 0) ? root : nil
        }
        return nil
    }

    static func knownProject(_ path: String, roots: [String]) -> Bool {
        guard path.hasPrefix("/"), path != "/", path != NSHomeDirectory(),
              !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return false }
        if roots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
        let repos = Set(roots.map { ($0 as NSString).lastPathComponent })
        return checkout(path, knownRepos: repos, knownRoot: nil) != nil
    }

    init(path: String, repositories: [String] = [], linked: WorktreeStatus? = nil, branch: String? = nil) {
        let leaf = (path as NSString).lastPathComponent
        let base: String
        let repo: String
        if let range = path.range(of: Self.claude),
           let folder = path[range.upperBound...].split(separator: "/").first {
            base = String(path[..<range.upperBound]) + folder
            repo = (String(path[..<range.lowerBound]) as NSString).lastPathComponent
            context = "Claude · " + folder
        } else if path.hasPrefix(Self.codex), path.dropFirst(Self.codex.count).split(separator: "/").count >= 2 {
            let parts = path.dropFirst(Self.codex.count).split(separator: "/")
            base = Self.codex + parts.prefix(2).joined(separator: "/")
            repo = String(parts[1])
            context = "Codex · " + parts[0]
        } else if let linked {
            base = linked.id
            repo = linked.repoName
            context = "Worktree · " + linked.name
        } else {
            base = repositories.filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? path
            repo = (base as NSString).lastPathComponent
            context = nil
        }
        title = path == base ? repo : repo + " / " + leaf
        checkoutPath = base
        self.branch = branch ?? linked?.entry.branch
    }

    // Only read a small local HEAD file. A checkout's .git pointer must resolve
    // into a known repository, never an arbitrary location named by project data.
    static func localBranch(_ path: String, roots: [String]) -> String? {
        guard StorageSafety.realDirectory(path) else { return nil }
        func read(_ file: String) -> String? {
            guard let info = try? FileManager.default.attributesOfItem(atPath: file),
                  info[.type] as? FileAttributeType == .typeRegular,
                  let size = info[.size] as? NSNumber, size.intValue <= 4096 else { return nil }
            return try? String(contentsOfFile: file, encoding: .utf8)
        }
        var git = path + "/.git"
        if !StorageSafety.realDirectory(git) {
            guard let pointer = read(git), pointer.hasPrefix("gitdir: ") else { return nil }
            let directory = String(pointer.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
            let target = directory.hasPrefix("/") ? directory : path + "/" + directory
            git = (target as NSString).standardizingPath
            let parent = (git as NSString).deletingLastPathComponent
            guard parent.hasSuffix("/.git/worktrees"), StorageSafety.realDirectory(git),
                  let key = DirectoryKey(parent),
                  roots.contains(where: { root in
                      let directory = root + "/.git/worktrees"
                      return directory.caseInsensitiveCompare(parent) == .orderedSame
                          && StorageSafety.realDirectory(directory) && DirectoryKey(directory) == key
                  }) else { return nil }
        }
        return read(git + "/HEAD").flatMap(GitService.branchName)
    }
}

struct CPUHistory {
    private(set) var values = [Double]()
    private(set) var last: Date?
    private var start: Date?

    mutating func record(_ cpu: Double, at date: Date) {
        if let last, date.timeIntervalSince(last) > 30 { self = CPUHistory() }
        values = Array((values + [cpu]).suffix(12))
        last = date
        start = cpu >= 100 ? start ?? date : nil
    }

    var sustained: Bool {
        guard let start, let last else { return false }
        return values.count >= 3 && last.timeIntervalSince(start) >= 16
    }
}

struct FolderSize {
    let date: Date
    let bytes: Int64?
    let sharedInstall: Bool
    let nestedWorktrees: Int

    func needsRefresh(at now: Date) -> Bool {
        now.timeIntervalSince(date) >= (bytes == nil ? 60 : 300)
    }

    static func measure(_ path: String) async -> Self {
        // Never walk arbitrary server working directories or follow dependency links.
        let home = NSHomeDirectory()
        guard path != "/", path != home, StorageSafety.realDirectory(path), let key = DirectoryKey(path) else {
            return Self(date: Date(), bytes: nil, sharedInstall: false, nestedWorktrees: 0)
        }
        let fm = FileManager.default
        let shared = (try? fm.destinationOfSymbolicLink(atPath: path + "/node_modules")) != nil
        let folder = path + "/.claude/worktrees"
        let nested = StorageSafety.realDirectory(folder) ?
            (try? fm.contentsOfDirectory(atPath: folder).filter { !$0.hasPrefix(".") }.count) ?? 0 : 0
        let result = await Shell.run("/usr/bin/du", ["-skx", path], timeout: 60)
        let valid = result.ok && result.stderr.isEmpty && key == DirectoryKey(path)
        return Self(date: Date(), bytes: valid ? WorktreeService.parseDiskUsage(result.stdout) : nil,
                    sharedInstall: shared, nestedWorktrees: nested)
    }
}
