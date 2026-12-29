import Foundation

/// A mount and inode identify aliases without folding distinct case-sensitive names.
struct DirectoryKey: Hashable, Sendable {
    let device: dev_t
    let node: ino_t

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        device = info.st_dev
        node = info.st_ino
    }
}

struct TreeFootprint: Equatable, Sendable {
    var total: Int64
    var nested: Int64 = 0
    var pods: Int64 = 0
    var builds: Int64 = 0

    /// Categorise disjoint directory subtrees. Children of a counted folder are
    /// already in its size, e.g. Pods/build and node_modules/*/node_modules.
    static func parse(_ output: String, root: String) -> Self? {
        let sizes = ToolsService.parseDiskUsage(output)
        guard let total = sizes[root], sizes.count == output.split(separator: "\n").count,
              sizes.keys.allSatisfy({ $0 == root || $0.hasPrefix(root + "/") }) else { return nil }
        var result = Self(total: total)
        let categories: Set<String> = ["node_modules", "Pods", "build", ".next", "dist", ".build"]
        var remaining = total
        for (path, bytes) in sizes where path.hasPrefix(root + "/") {
            let parts = path.dropFirst(root.count + 1).split(separator: "/")
            guard let name = parts.last, categories.contains(String(name)),
                  !parts.dropLast().contains(where: { categories.contains(String($0)) }) else { continue }
            guard bytes <= remaining else { return nil }
            remaining -= bytes
            switch name {
            case "node_modules": if parts.count > 1 { result.nested += bytes }
            case "Pods": result.pods += bytes
            default: result.builds += bytes
            }
        }
        return result
    }

    static func measure(_ path: String) async -> Self? {
        guard StorageSafety.realDirectory(path), let key = DirectoryKey(path) else { return nil }
        let result = await Shell.run("/usr/bin/du", ["-kx", "-d", "4", path], timeout: 300)
        guard result.ok, result.stderr.isEmpty, key == DirectoryKey(path) else { return nil }
        return parse(result.stdout, root: path)
    }
}

struct ReviewTotals {
    var measured: Int64 = 0
    var installs: Int64 = 0
    var checkouts: Int64 = 0
    var caches: Int64 = 0
    var incomplete = 0
    var protected: Int64 { measured - reviewable }
    var reviewable: Int64 { installs + checkouts + caches }

    init(_ rows: [WorktreeStatus], caches: [ToolsService.CacheUsage]) {
        for row in rows {
            guard let bytes = row.bytes, !row.measurementFailed else { incomplete += 1; continue }
            measured += bytes
            if row.canTrim { installs += min(bytes, row.dependencies.bytes) }
            else if WorktreeService.isBulkRemovable(row) { checkouts += bytes }
        }
        for cache in caches {
            measured += cache.bytes
            if cache.blocked == nil { self.caches += cache.bytes }
        }
    }
}

/// Inventory of selected build outputs and read-only locations. Only explicitly
/// validated leaf paths can ever reach the cleanup service.
struct StorageInventory: Sendable {
    typealias Usage = ToolsService.CacheUsage
    var items: [Usage] = []
    var skipped: [String] = []

    static let xcode = "Library/Developer/Xcode/DerivedData"
    static let claude = "Library/Application Support/Claude/simulator-builds"

    static func allow(_ relative: String) -> Bool {
        if ToolsService.devCaches.contains(where: { $0.path == relative }) { return true }
        let parts = relative.components(separatedBy: "/")
        if parts.count == 7, relative.hasPrefix(claude + "/"),
           parts[4].allSatisfy(\.isHexDigit), !parts[4].isEmpty,
           parts.suffix(2) == ["DerivedData", "Build"] { return true }
        return parts.count == 6 && relative.hasPrefix(xcode + "/") && parts[5] == "Build"
            && parts[4].range(of: #"^.+-[a-z]{28}$"#, options: .regularExpression) != nil
    }

    private struct Target {
        let name: String
        let path: String
        let scope: String
        let keep: String?
    }

    static func scan(home: String = NSHomeDirectory(), busy: [String]) async -> Self {
        let home = home.hasPrefix("/var/") ? "/private" + home : home
        var report = Self()
        var targets = [Target]()
        let fm = FileManager.default
        func add(_ name: String, _ relative: String, scope: String? = nil, keep: String? = nil) {
            let path = home + "/" + relative
            var info = stat()
            guard lstat(path, &info) == 0 else {
                if errno != ENOENT { report.skipped.append(name) }
                return
            }
            guard StorageSafety.realDirectory(path) else {
                report.skipped.append(name)
                return
            }
            targets.append(Target(name: name, path: path, scope: scope.map { home + "/" + $0 } ?? path, keep: keep))
        }
        for item in ToolsService.devCaches {
            let scope = item.path.hasPrefix(xcode + "/") ? xcode : nil
            add(item.name, item.path, scope: scope)
        }
        func directories(_ relative: String) -> [String] {
            let parent = home + "/" + relative
            guard StorageSafety.realDirectory(parent) else {
                if fm.fileExists(atPath: parent) { report.skipped.append(relative) }
                return []
            }
            guard let children = try? fm.contentsOfDirectory(atPath: parent) else {
                report.skipped.append(relative)
                return []
            }
            return children.sorted().filter { !$0.hasPrefix(".") && DirectoryKey(parent + "/" + $0) != nil }
        }
        for project in directories(xcode) where !project.hasSuffix(".noindex") {
            let base = xcode + "/" + project
            let name = String(project.dropLast(29))
            if allow(base + "/Build") {
                add("Xcode · " + name, base + "/Build", scope: base)
                add(name + " logs", base + "/Logs", keep: "Build history")
                add(name + " index", base + "/Index.noindex", keep: "Xcode index")
            } else {
                add(project, base, keep: "Unrecognised Xcode folder")
            }
        }
        for project in directories(claude) {
            let base = claude + "/" + project + "/DerivedData"
            let name = "Claude simulator · " + project.prefix(6)
            add(name, base + "/Build", scope: claude + "/" + project, keep: allow(base + "/Build") ? nil : "Unknown build layout")
            add(name + " logs", base + "/Logs", keep: "Build history")
        }
        for (name, path, reason) in [
            ("Claude history", ".claude/projects", "Project history"),
            ("Codex sessions", ".codex/sessions", "Session history"),
            ("Claude virtual machines", "Library/Application Support/Claude/vm_bundles", "Managed by Claude"),
            ("Docker data", "Library/Containers/com.docker.docker/Data/vms", "May contain volumes"),
            ("Simulator devices", "Library/Developer/CoreSimulator/Devices", "Device data"),
            ("iOS symbols", "Library/Developer/Xcode/iOS DeviceSupport", "Device symbols"),
            ("tvOS symbols", "Library/Developer/Xcode/tvOS DeviceSupport", "Device symbols"),
            ("Xcode archives", "Library/Developer/Xcode/Archives", "Distribution archives"),
            ("XcodeBuildMCP", "Library/Developer/XcodeBuildMCP/workspaces", "May contain logs")
        ] { add(name, path, keep: reason) }
        var seen = Set<DirectoryKey>()
        for target in targets {
            let path = target.path
            guard let key = DirectoryKey(path), seen.insert(key).inserted else { continue }
            guard let bytes = await WorktreeService.diskUsage(of: path), key == DirectoryKey(path) else {
                report.skipped.append(target.name)
                continue
            }
            guard bytes > 0 else { continue }
            var reason = target.keep
            if reason == nil {
                if !StorageSafety.allowedCache(path, home: home) { reason = "Protected location" }
                else if StoragePins.contains(path) { reason = "Pinned" }
                else if WorktreeService.isInUse(target.scope, cwds: busy) {
                    reason = busy.isEmpty ? "Activity unknown" : "In use"
                }
            }
            report.items.append(.init(name: target.name, path: path, bytes: bytes, inode: key.node,
                                      device: key.device, blocked: reason, scope: target.scope))
        }
        report.items.sort { $0.bytes == $1.bytes ? $0.path < $1.path : $0.bytes > $1.bytes }
        return report
    }
}

/// Do not total a checkout twice or suggest removing a parent containing another checkout.
struct CheckoutPlan: Sendable {
    typealias Job = (repo: WorktreeService.Repository, entry: WorktreeEntry)
    var jobs: [Job] = []
    var protected = Set<String>()
    var skipped = 0
    var duplicates = 0

    init(_ repositories: [WorktreeService.Repository]) {
        var seen: [DirectoryKey: String] = [:]
        skipped = repositories.filter(\.incomplete).count
        let candidates = repositories.flatMap { repo in repo.worktrees.map { (repo: repo, entry: $0) } }
            .sorted { $0.entry.path < $1.entry.path }
        for job in candidates {
            let path = job.entry.path
            var marker = stat()
            guard StorageSafety.realDirectory(path), let key = DirectoryKey(path),
                  lstat(path + "/.git", &marker) == 0, marker.st_mode & S_IFMT == S_IFREG,
                  marker.st_flags & UInt32(SF_DATALESS) == 0 else {
                skipped += 1
                continue
            }
            if let first = seen[key] {
                duplicates += 1
                protected.insert(first)
                continue
            }
            if let parent = jobs.first(where: { path.hasPrefix($0.entry.path + "/") }) {
                protected.insert(parent.entry.path)
                duplicates += 1
                continue
            }
            seen[key] = path
            jobs.append(job)
        }
    }
}
