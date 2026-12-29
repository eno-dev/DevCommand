import SwiftUI
import UserNotifications
import CryptoKit

struct StorageSample: Codable, Identifiable {
    let date: Date
    let free: Int64?
    let worktrees: Int64
    let caches: Int64
    var complete: Bool?
    var scope: Data?
    var id: Date { date }

    static func scopeID(_ roots: [String]) -> Data {
        let key = Set(roots).sorted().joined(separator: "\0")
        return Data(SHA256.hash(data: Data(key.utf8)))
    }

    // Compare a complete scan against the oldest comparable scan in the
    // last day. Allow ten minutes of jitter for a slow daily scheduled scan.
    static func dailyGrowth(_ newestFirst: [Self]) -> Int64? {
        guard let latest = newestFirst.first, latest.complete == true, latest.worktrees >= 0 else { return nil }
        guard let baseline = newestFirst.dropFirst().last(where: { prior in
            let elapsed = latest.date.timeIntervalSince(prior.date)
            return prior.complete == true && prior.scope == latest.scope && prior.worktrees >= 0
                && elapsed > 0 && elapsed <= 86_400 + 600
        }) else { return nil }
        return latest.worktrees - baseline.worktrees
    }
}

@MainActor
final class StorageMonitor: ObservableObject {
    static let shared = StorageMonitor()
    @Published var free = StorageSafety.free
    @Published var message: String?
    @Published var policy = load(StoragePolicy.self, "policy") ?? StoragePolicy() {
        didSet {
            save(policy, "policy")
            if oldValue.interval != policy.interval { schedule() }
        }
    }
    @Published private(set) var history = load([StorageSample].self, "history") ?? []
    @Published private(set) var caches: [ToolsService.CacheUsage] = []
    @Published private(set) var skipped: [String] = []
    @Published private(set) var processing = false
    var growthBytes: Int64? { StorageSample.dailyGrowth(history) }
    private var timer: Timer?
    private var lastWarning: String?

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: "storage." + key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: "storage." + key)
    }

    func schedule() {
        timer?.invalidate()
        guard policy.interval > 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(policy.interval) * 3600, repeats: true) { _ in
            Task { @MainActor in await StorageMonitor.shared.scan(scheduled: true) }
        }
        timer?.tolerance = 60
    }

    func authorize() async {
        guard Bundle.main.bundleIdentifier != nil,
              (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) == true else {
            policy.notifications = false
            message = "Allow notifications in System Settings for the bundled app."
            return
        }
        policy.notifications = true
    }

    func scan(scheduled: Bool = false, verifyGitHub: Bool = false) async {
        let scanner = WorktreeScanner.shared
        guard !processing, !scanner.isBusy else { return }
        processing = true
        defer { processing = false }
        let busy = await WorktreeService.pathsInUse()
        async let measured = StorageInventory.scan(busy: busy)
        let roots = SettingsStore.shared.devRoots
        await scanner.scan(roots: roots, verifyGitHub: !scheduled && verifyGitHub, busyPaths: busy)
        let inventory = await measured
        caches = inventory.items
        skipped = inventory.skipped
        free = StorageSafety.free
        let used = scanner.worktrees.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        let complete = scanner.skipped == 0 && scanner.worktrees.allSatisfy { $0.bytes != nil && !$0.measurementFailed }
        if scheduled, policy.permitsScheduledPurge(free: free),
           let npm = caches.first(where: { $0.name == "npm" && $0.blocked == nil }) {
            await clear([npm], automatic: true)
        }
        history.insert(StorageSample(date: Date(), free: self.free, worktrees: used,
                                    caches: caches.reduce(0) { $0 + $1.bytes },
                                    complete: complete, scope: StorageSample.scopeID(roots)), at: 0)
        history = Array(history.prefix(30))
        save(history, "history")
        let warning = policy.warning(free: free, used: used, growth: growthBytes)
        if let warning, warning != lastWarning, policy.notifications, Bundle.main.bundleIdentifier != nil {
            let content = UNMutableNotificationContent()
            content.title = warning
            if warning == StoragePolicy.Alert.growth.rawValue, let growth = growthBytes {
                content.body = "Worktrees grew by \(ToolsService.formatBytes(growth)) in the last day."
            } else {
                content.body = "Review \(ToolsService.formatBytes(used)) of worktrees in DevCommand."
            }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "disk", content: content, trigger: nil))
        }
        lastWarning = warning
    }

    private func clear(_ selected: [ToolsService.CacheUsage], automatic: Bool = false) async {
        let result = await ToolsService.clearDevCaches(selected, automatic: automatic)
        message = result.ok ? result.stdout : result.stderr
        let inventory = await StorageInventory.scan(busy: WorktreeService.pathsInUse())
        caches = inventory.items
        skipped = inventory.skipped
        free = StorageSafety.free
    }

    func review(_ selected: [ToolsService.CacheUsage]) async {
        guard !processing, !WorktreeScanner.shared.isBusy, !selected.isEmpty else { return }
        processing = true
        defer { processing = false }
        await clear(selected)
    }
}
