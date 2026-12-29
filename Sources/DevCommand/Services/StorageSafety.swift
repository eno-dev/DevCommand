import Foundation
import CryptoKit

struct StoragePolicy: Codable, Equatable {
    var low = 100, critical = 40, budget = 50
    var dependencyDays = 7, mergedDays = 3
    var interval = 0
    var automatic = false, notifications = false
    // Older policy JSON has no daily limit. Preserve all its existing settings.
    var dailyGrowthGB: Int?
    var dailyLimitGB: Int {
        get { min(2000, max(1, dailyGrowthGB ?? 5)) }
        set { dailyGrowthGB = min(2000, max(1, newValue)) }
    }

    func permitsScheduledPurge(free: Int64?) -> Bool {
        guard automatic, [6, 24, 168].contains(interval), (1...999).contains(critical),
              critical < low, let free, free >= 0 else { return false }
        return free < Int64(critical) * 1_000_000_000
    }

    enum Alert: String {
        case critical = "Critical disk space"
        case low = "Low disk space"
        case budget = "Worktree budget exceeded"
        case growth = "Daily worktree growth limit reached"
    }

    func alert(free: Int64?, used: Int64, growth: Int64? = nil) -> Alert? {
        if let free {
            if free < Int64(critical) * 1_000_000_000 { return .critical }
            if free < Int64(low) * 1_000_000_000 { return .low }
        }
        if used > Int64(budget) * 1_000_000_000 { return .budget }
        if let growth, growth >= Int64(dailyLimitGB) * 1_000_000_000 { return .growth }
        return nil
    }

    func warning(free: Int64?, used: Int64, growth: Int64? = nil) -> String? {
        alert(free: free, used: used, growth: growth)?.rawValue
    }
}

enum Dependencies: Equatable, Sendable {
    case absent, shared, unknown
    case local(bytes: Int64, identity: UInt64, fingerprint: String?)
    var bytes: Int64 {
        if case let .local(size, _, _) = self { return size }
        return 0
    }
}

extension WorktreeStatus {
    var agent: String {
        if id.contains("/.claude/worktrees/") { return "Claude" }
        if id.contains("/.codex/worktrees/") || id.contains("/Documents/Codex/") { return "Codex" }
        return "Git"
    }
    var canTrim: Bool { protectionReason == nil }

    /// One reason for the review UI and the execution guard. A verified install
    /// can be moved independently of whether the branch has merged.
    var protectionReason: String? {
        if pinned { return "Pinned in DevCommand" }
        if entry.isBare || entry.isPrunable { return "Checkout unavailable" }
        if entry.isLocked { return "Git lock" }
        if inUse { return "Open files or activity unknown" }
        if measurementFailed { return "Size unavailable" }
        if uncommitted == nil { return "Status unavailable" }
        if uncommitted != 0 { return "Local changes" }
        if protectedFiles { return "Ignored files or incomplete inspection" }
        if merge == .unknown { return "Ancestry unconfirmed" }
        if dependencies == .shared { return "Shared link" }
        if dependencies == .absent { return "No local install" }
        guard case .local(let size, _, .some) = dependencies, size > 0 else { return "Unverified install" }
        return nil
    }

    var reason: String {
        if WorktreeService.isBulkRemovable(self) { return "In default branch" }
        return protectionReason ?? "Local npm install"
    }
}

enum StorageSafety {
    static var free: Int64? {
        let values = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        return (values?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    static func change(since before: Int64?) -> String {
        guard let before, let after = free else { return "Free space unavailable" }
        return "Disk free " + (after >= before ? "+" : "−") + ToolsService.formatBytes(abs(after - before))
    }

    static func realDirectory(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("\n"), !path.contains("\t") else { return false }
        var parent = ""
        for component in path.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            guard !component.isEmpty, component != ".", component != ".." else { return false }
            parent += "/" + component
            guard (try? FileManager.default.attributesOfItem(atPath: parent)[.type] as? FileAttributeType) == .typeDirectory else { return false }
        }
        return !parent.isEmpty
    }

    static func allowedCache(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        path.hasPrefix(home + "/") && realDirectory(path)
            && StorageInventory.allow(String(path.dropFirst(home.count + 1)))
    }

    static func identity(_ path: String) -> UInt64? {
        guard let info = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (info[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    // The lock and package manifest must be regular, tracked files. A lockfile alone
    // cannot establish that an arbitrary directory named node_modules is disposable.
    static func fingerprint(_ root: String) -> String? {
        var data = Data()
        var locked = [String: Any]()
        for name in ["pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb", "npm-shrinkwrap.json"] {
            if FileManager.default.fileExists(atPath: root + "/" + name) { return nil }
        }
        for name in ["package.json", "package-lock.json", "node_modules/.package-lock.json"] {
            let path = root + "/" + name
            guard (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeRegular,
                  let file = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let json = try? JSONSerialization.jsonObject(with: file) as? [String: Any] else { return nil }
            if name == "package.json" {
                guard json["workspaces"] == nil else { return nil }
            } else {
                guard let packages = json["packages"] as? [String: Any] else { return nil }
                if name == "package-lock.json" { locked = packages }
                else {
                    // An empty or root-only hidden lock cannot identify a real install.
                    guard packages.keys.contains(where: { !$0.isEmpty }) else { return nil }
                    for (key, value) in packages where !key.isEmpty {
                        let parts = key.split(separator: "/", omittingEmptySubsequences: false)
                        guard parts.first == "node_modules", parts.count >= 2,
                              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                              let installed = value as? [String: Any], let expected = locked[key] as? [String: Any],
                              let version = installed["version"] as? String, !version.isEmpty,
                              version == expected["version"] as? String,
                              installed["link"] as? Bool != true, expected["link"] as? Bool != true,
                              let integrity = installed["integrity"] as? String,
                              !integrity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              integrity == expected["integrity"] as? String else { return nil }
                    }
                }
            }
            data.append(file)
            data.append(0)
        }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    static func inspect(_ root: String) async -> Dependencies {
        let path = root + "/node_modules"
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: path)) != nil { return .shared }
        guard fm.fileExists(atPath: path) else { return .absent }
        guard realDirectory(path), let inode = identity(path),
              let size = await WorktreeService.diskUsage(of: path) else { return .unknown }
        let tracked = await WorktreeService.run(["ls-files", "--error-unmatch", "--", "package.json", "package-lock.json"], in: root)
        let vendored = await WorktreeService.run(["ls-files", "--", "node_modules"], in: root)
        let eligible = tracked.ok && vendored.ok && vendored.stdout.isEmpty
        return .local(bytes: size, identity: inode, fingerprint: eligible ? fingerprint(root) : nil)
    }

    static func trim(_ original: WorktreeStatus) async throws {
        let path = original.id + "/node_modules"
        guard original.canTrim, let directoryID = original.directoryID, let key = original.directoryKey,
              let current = await WorktreeService.recheck(original, busyPaths: WorktreeService.pathsInUse()),
              current.directoryID == directoryID, current.entry == original.entry, current.canTrim, current.dependencies == original.dependencies,
              case let .local(_, inode, hash) = current.dependencies,
              realDirectory(path), inode == identity(path), fingerprint(original.id) == hash,
              !WorktreeService.isInUse(original.id, cwds: await WorktreeService.pathsInUse()),
              realDirectory(path), key == DirectoryKey(original.id), inode == identity(path), !original.pinned
        else { throw CocoaError(.fileWriteNoPermission) }
        // Recoverable even if an unusual package contains hand-edited files.
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
    }
}

enum StoragePins {
    private static let key = "storage.pins"
    static var paths: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func contains(_ path: String) -> Bool {
        paths.contains { $0.caseInsensitiveCompare(path) == .orderedSame }
    }
    static func toggle(_ path: String) {
        var updated = paths
        if contains(path) { updated = updated.filter { $0.caseInsensitiveCompare(path) != .orderedSame } }
        else { updated.insert(path) }
        UserDefaults.standard.set(Array(updated), forKey: key)
    }
}
