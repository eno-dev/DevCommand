import Foundation

struct ProjectLoad: Identifiable, Equatable {
    let id: String
    var cpu = 0.0
    var memory: Int64 = 0
    var agents: [String] = []
    var count = 0
    var processes = [ProcessReading]()
}

struct CleanupHint: Identifiable {
    enum Kind: Int { case install, download, build, checkout }
    let id: String
    let title: String
    let bytes: Int64
    let kind: Kind
}

enum CommandCenter {
    static func loads(_ output: String, paths: [Int:String], roots: [String]) -> [ProjectLoad] {
        let sorted = roots.sorted { $0.count > $1.count }
        var groups = [String:ProjectLoad]()
        let knownRepos = Set(roots.map { ($0 as NSString).lastPathComponent })
        var seen = Set<Int>()
        for line in output.split(separator: "\n") {
            let parts = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard parts.count == 4, let pid = Int(parts[0]), let path = paths[pid],
                  let cpu = Double(parts[1]), cpu.isFinite, cpu >= 0,
                  let kb = Int64(parts[2]), kb >= 0, kb < Int64.max / 1024,
                  pid > 0, seen.insert(pid).inserted else { continue }
            let known = sorted.first(where: { path == $0 || path.hasPrefix($0 + "/") })
            let checkout = ResourceLocation.checkout(path, knownRepos: knownRepos, knownRoot: known)
            guard let root = checkout ?? known else { continue }
            var item = groups[root] ?? ProjectLoad(id: root)
            guard item.memory <= Int64.max - kb * 1024, (item.cpu + cpu).isFinite else { continue }
            item.cpu += cpu
            item.memory += kb * 1024
            item.count += 1
            // ps comm is the executable only. Never surface arguments, tokens or environment.
            let executable = (String(parts[3]) as NSString).lastPathComponent
            item.processes.append(ProcessReading(id: pid, name: executable, cpu: cpu, memory: kb * 1024))
            let command = executable.lowercased()
            if command == "claude" || command == "codex" { item.agents.append(command.capitalized) }
            groups[root] = item
        }
        return groups.values.sorted { $0.cpu == $1.cpu ? $0.id < $1.id : $0.cpu > $1.cpu }
    }

    static func rank(_ title: String, query: String) -> Int? {
        let search = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let target = title.lowercased()
        if search.isEmpty || target.hasPrefix(search) { return 0 }
        return search.split(whereSeparator: \.isWhitespace).allSatisfy { target.contains($0) } ? 1 : nil
    }

    // Risk first, then measured footprint. Never count one tree twice.
    static func hints(_ rows: [WorktreeStatus], caches: [ToolsService.CacheUsage]) -> [CleanupHint] {
        var list = caches.filter { $0.bytes > 0 && $0.blocked == nil }.map { cache in
            CleanupHint(id: cache.path, title: cache.name, bytes: cache.bytes,
                        kind: cache.isBuild ? .build : .download)
        }
        for row in rows {
            guard let bytes = row.bytes, !row.measurementFailed, bytes >= row.dependencies.bytes else { continue }
            let title = row.displayLocation
            if row.canTrim {
                list.append(.init(id: row.id, title: title, bytes: row.dependencies.bytes, kind: .install))
            } else if WorktreeService.isBulkRemovable(row), bytes > 0 {
                list.append(.init(id: row.id, title: title, bytes: bytes, kind: .checkout))
            }
        }
        return list.sorted {
            if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
        }
    }

    static func breakdown(_ rows: [WorktreeStatus], caches: [ToolsService.CacheUsage]) -> [Int64] {
        let measured = rows.filter { $0.bytes != nil && !$0.measurementFailed }
        return [measured.reduce(0) { $0 + min($1.bytes ?? 0, $1.dependencies.bytes) },
         measured.reduce(0) { $0 + max(0, ($1.bytes ?? 0) - $1.dependencies.bytes) },
         caches.reduce(0) { $0 + $1.bytes }]
    }

    static func resources(roots: [String]) async -> [ProjectLoad]? {
        async let listing = Shell.run("/bin/ps", ["-ww", "-U", String(getuid()), "-o", "pid=,%cpu=,rss=,comm="],
                                      extraEnv: ["LC_ALL":"C"], timeout: 8)
        let files = await Shell.run("/usr/sbin/lsof", ["-nP","-a","-u",String(getuid()),"-d","cwd","-Fpn"], timeout: 8)
        let processes = await listing
        guard files.ok, processes.ok, !files.stdout.isEmpty, !processes.stdout.isEmpty else { return nil }
        return loads(processes.stdout, paths: BundlerService.parseCwds(files.stdout), roots: roots)
    }
}


extension WorktreeStatus {
    var displayLocation: String {
        let parent = ((id as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let label = agent == "Codex" && parent != "worktrees" ? parent + "/" + name : name
        return repoName == name ? label : repoName + " / " + label
    }
}

extension CommandCenter {
    struct InstallGroup: Equatable {
        let repo: String
        var count = 0
        var bytes: Int64 = 0
    }

    static func repeatedInstalls(_ rows: [WorktreeStatus]) -> [InstallGroup] {
        let groups = Dictionary(grouping: rows.filter { $0.bytes != nil && !$0.measurementFailed }, by: \.repoPath)
        return groups.compactMap { path, rows -> InstallGroup? in
            var sets: [String: [Int64]] = [:]
            for row in rows {
                if case let .local(bytes, _, .some(key)) = row.dependencies {
                    sets[key, default: []].append(bytes)
                }
            }
            let repeated = sets.values.filter { $0.count > 1 }.flatMap { $0 }
            guard !repeated.isEmpty else { return nil }
            return InstallGroup(repo: path, count: repeated.count, bytes: repeated.reduce(0, +))
        }.sorted { $0.bytes == $1.bytes ? $0.repo < $1.repo : $0.bytes > $1.bytes }
    }
}
