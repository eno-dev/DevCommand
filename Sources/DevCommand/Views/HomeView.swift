import SwiftUI

struct ResourceRoots {
    let matching: [String]
    let repositories: [String]

    init(repositories: [String] = [], projects: [String] = []) {
        matching = Array(Set(repositories + projects))
        // Nested packages own their process samples, but inherit the enclosing checkout's name and HEAD.
        self.repositories = repositories
    }

    func location(for path: String, linked: WorktreeStatus? = nil, branch: String? = nil) -> ResourceLocation {
        ResourceLocation(path: path, repositories: repositories, linked: linked, branch: branch)
    }
}

@MainActor final class ActivityMonitor: ObservableObject {
    static let shared = ActivityMonitor()
    @Published var servers: [ActiveBundler] = []
    @Published var sims: [Simulator] = []
    @Published var loads: [ProjectLoad]? {
        didSet { pruneDiskCache() }
    }
    @Published var projects: [DevProject] = []
    @Published var disk: [String:FolderSize] = [:]
    @Published var measuring: String?
    @Published var history: [String:CPUHistory] = [:]
    @Published var locations: [String:ResourceLocation] = [:]
    @Published var updated: Date?
    @Published var refreshing = false
    private(set) var roots = ResourceRoots()
    private var lastDiscovery: Date?

    func refresh(force: Bool = false) async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let folders = SettingsStore.shared.devRoots
        async let live = BundlerService.active()
        async let booted = SimulatorService.list()
        if force || lastDiscovery == nil || (lastDiscovery?.timeIntervalSinceNow ?? 0) < -60 {
            projects = await ProjectService.scan(roots: folders)
            let repos = await Task.detached { WorktreeService.findRepositories(in: folders) }.value
            roots = ResourceRoots(repositories: repos, projects: projects.map(\.path))
            lastDiscovery = Date()
        }
        let active = await live
        let worktrees = WorktreeScanner.shared.worktrees
        let paths = roots.matching + worktrees.map(\.id) + active.map(\.cwd).filter { !$0.isEmpty && $0 != "/" && $0 != NSHomeDirectory() }
        let metrics = await CommandCenter.resources(roots: Array(Set(paths)))
        let devices = await booted
        guard !Task.isCancelled else { return }
        let loaded = metrics ?? []
        let names = await Task.detached(priority: .utility) { [roots] in
            var result = [String: ResourceLocation]()
            for load in loaded {
                let path = load.id
                let linked = worktrees.first { path == $0.id || path.hasPrefix($0.id + "/") }
                let location = roots.location(for: path, linked: linked)
                guard ResourceLocation.knownProject(path, roots: roots.matching) else {
                    result[path] = location
                    continue
                }
                let branch = ResourceLocation.localBranch(location.checkoutPath, roots: roots.repositories)
                result[path] = roots.location(for: path, linked: linked, branch: branch)
            }
            return result
        }.value
        guard !Task.isCancelled else { return }
        locations = names
        let now = Date()
        var next = [String: CPUHistory]()
        for row in loaded {
            var trend = history[row.id] ?? CPUHistory()
            trend.record(row.cpu, at: now)
            next[row.id] = trend
        }
        history = next
        loads = metrics
        servers = active
        sims = devices.flatMap(\.devices).filter(\.isBooted)
        StorageMonitor.shared.free = StorageSafety.free
        updated = Date()
    }

    func canMeasure(_ path: String) -> Bool {
        ResourceLocation.knownProject(path, roots: roots.matching)
    }

    // Current rows (including “Include idle”) keep their sizes until remeasured.
    // Keep a small set of fresh results across brief gaps in process detection.
    private func pruneDiskCache() {
        guard !disk.isEmpty else { return }
        let current = Set(projects.map(\.path)).union((loads ?? []).map(\.id))
        let now = Date()
        let recentLimit = 128
        let recent = disk.filter { !current.contains($0.key) && !$0.value.needsRefresh(at: now) }
        var keep = current
        if recent.count > recentLimit {
            keep.formUnion(recent.sorted { $0.value.date > $1.value.date }.prefix(recentLimit).map(\.key))
        } else {
            keep.formUnion(recent.keys)
        }
        if !disk.keys.allSatisfy(keep.contains) {
            disk = disk.filter { keep.contains($0.key) }
        }
    }

    // Keep expensive disk walks independent of the CPU sampling loop.
    func measure(_ path: String) async {
        guard measuring == nil, canMeasure(path), !WorktreeScanner.shared.isBusy else { return }
        measuring = path
        disk[path] = await FolderSize.measure(path)
        measuring = nil
    }
}

struct HomeView: View {
    @ObservedObject var activity = ActivityMonitor.shared
    @ObservedObject private var storage = StorageMonitor.shared
    @ObservedObject private var scanner = WorktreeScanner.shared
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.controlActiveState) private var state
    @State private var focus = "Projects"
    @State private var sort = ResourceSort()
    @PanelFilters private var filters
    @State private var expanded: String?
    @State private var visible = Set<String>()
    let navigate: (DeckSection) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Workspace").font(.system(size: 21, weight: .semibold))
                    Spacer()
                    if let date = activity.updated {
                        Text(date, style: .time).font(.caption).foregroundStyle(.secondary)
                    }
                    Button { Task { await activity.refresh(force: true) } } label: {
                        Image(systemName: "arrow.clockwise")
                    }.buttonStyle(SubtleIconButtonStyle()).keyboardShortcut("r").disabled(activity.refreshing)
                    .help("Refresh activity  ⌘R")
                }
                HStack(spacing: 8) {
                    metric("Servers", "antenna.radiowaves.left.and.right", activity.servers.count)
                    metric("Agents", "terminal", activity.loads?.flatMap(\.agents).count)
                    metric("Simulators", "iphone", activity.sims.count)
                }
                if settings.sectionEnabled(.storage) { storageStrip }
                HStack {
                    Text(focus == "Projects" ? "Project resources" : focus).font(.headline)
                    Spacer()
                    if focus == "Projects" {
                        Toggle("Include idle", isOn: $filters.includeIdle).controlSize(.small)
                    } else {
                        Button("All projects") { focus = "Projects" }.buttonStyle(.link)
                    }
                }
                details
            }.padding(16)
        }
        .task(id: state) {
            guard state != .inactive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled else { return }
                guard focus == "Projects" || focus == "Agents", activity.loads != nil,
                      activity.measuring == nil, !scanner.isBusy else { continue }
                if let path = sort.nextMeasurement(visible: visible, matching: matchingLoads.map(\.id),
                                                   disk: activity.disk, allowed: activity.canMeasure) {
                    await activity.measure(path)
                }
            }
        }
        .task(id: state) {
            guard state != .inactive else { return }
            while !Task.isCancelled {
                await activity.refresh()
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    private func metric(_ name: String, _ symbol: String, _ count: Int?) -> some View {
        let color = focus == name ? Theme.action : Theme.accent
        return Button { focus = focus == name ? "Projects" : name } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol).foregroundStyle(color).font(.system(size: 15, weight: .medium))
                    Spacer()
                    Text(activity.updated == nil ? "…" : count.map(String.init) ?? "—")
                        .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                Text(name).font(.callout.weight(.medium))
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(color.opacity(focus == name ? 0.16 : 0.065), in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(focus == name ? color : Theme.hairline))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show " + name.lowercased())
    }

    private var storageStrip: some View {
        let warning = storage.policy.alert(free: storage.free, used: scanner.worktrees.reduce(0) { $0 + ($1.bytes ?? 0) }, growth: storage.growthBytes)
        return Button { navigate(.storage) } label: {
            HStack(spacing: 11) {
                Image(systemName: warning == nil ? "internaldrive" : "exclamationmark.triangle.fill")
                    .foregroundStyle(warning?.tint ?? Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(warning?.rawValue ?? "Disk space").font(.callout.weight(.semibold))
                    Text((storage.free.map(ToolsService.formatBytes) ?? "—") + " free · \(storage.policy.low) GB target")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Review").font(.callout.weight(.medium)).foregroundStyle(Theme.action)
                Image(systemName: "chevron.right").font(.caption)
            }.padding(12).background(Theme.chip.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    private var matchingLoads: [ProjectLoad] {
        guard let loads = activity.loads else { return [] }
        if focus == "Agents" { return loads.filter { !$0.agents.isEmpty } }
        guard filters.includeIdle else { return loads }
        let active = Set(loads.map(\.id))
        return loads + activity.projects.compactMap { active.contains($0.path) ? nil : ProjectLoad(id: $0.path) }
    }

    private var resourceRows: [ResourceTableRow] {
        sort.ordered(matchingLoads.map { load in
            ResourceTableRow(load: load, location: activity.locations[load.id] ?? activity.roots.location(for: load.id),
                             disk: activity.disk[load.id])
        })
    }

    @ViewBuilder private var details: some View {
        if activity.updated == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
        else if focus == "Servers" {
            if activity.servers.isEmpty { Text("No supported development servers detected.").foregroundStyle(.secondary) }
            ForEach(activity.servers) { server in
                HStack {
                    StatusDot(active: true)
                    Text(server.projectName)
                    Spacer()
                    if let url = URL(string: "http://localhost:\(server.port)") { Link("localhost:\(server.port)", destination: url) }
                }
            }
            if settings.sectionEnabled(.ports) { Button("Inspect all ports") { navigate(.ports) } }
        } else if focus == "Simulators" {
            if activity.sims.isEmpty { Text("No booted simulators detected.").foregroundStyle(.secondary) }
            ForEach(activity.sims) { sim in Label(sim.name, systemImage: sim.isTV ? "tv" : "iphone") }
            if settings.sectionEnabled(.sims) { Button("Manage simulators") { navigate(.sims) } }
        } else {
            let rows = resourceRows
            if activity.loads == nil { Text("Process metrics unavailable.").foregroundStyle(.secondary) }
            else if rows.isEmpty { Text(focus == "Agents" ? "No Claude or Codex processes matched to projects." : "No project processes detected. Include idle projects to measure disk use.").foregroundStyle(.secondary) }
            if !rows.isEmpty {
                ResourceSortHeader(sort: $sort)
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Divider()
                        ResourceRow(
                            row: row.load,
                            location: row.location,
                            history: activity.history[row.id] ?? CPUHistory(),
                            disk: row.disk,
                            allowed: activity.canMeasure(row.id),
                            measuring: activity.measuring,
                            expanded: expanded == row.id,
                            toggle: { expanded = expanded == row.id ? nil : row.id },
                            measure: { Task { await activity.measure(row.id) } }
                        )
                        .onAppear { visible.insert(row.id) }
                        .onDisappear { visible.remove(row.id) }
                    }
                }
            }
            Text("100% CPU = one core. Memory is summed RSS and can include shared pages. Folder totals include nested checkouts and may overlap.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

}

struct ResourceSortHeader: View {
    @Binding var sort: ResourceSort
    @State private var hovered: ResourceSort.Column?

    var body: some View {
        HStack(spacing: 8) {
            heading(.project)
            heading(.cpu, width: 60)
            heading(.memory, width: 86)
            heading(.disk, width: 82)
        }
    }

    private func heading(_ column: ResourceSort.Column, width: CGFloat? = nil) -> some View {
        let selected = sort.column == column
        let nextAscending = selected ? !sort.ascending : column == .project
        let pointsUp = selected ? sort.ascending : nextAscending
        let instruction = "Sort by \(column.rawValue), \(nextAscending ? "ascending" : "descending")"
        return Button { sort.select(column) } label: {
            HStack(spacing: 4) {
                let title = Text(column.rawValue.uppercased()).font(.caption.weight(.semibold)).lineLimit(1)
                if column == .project { title } else { Spacer(minLength: 0) }
                Image(systemName: pointsUp ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(selected ? Theme.action : Color.secondary)
                    .opacity(selected || hovered == column ? 1 : 0)
                    .accessibilityHidden(true)
                if column == .project { Spacer(minLength: 0) } else { title }
            }
            .foregroundStyle(selected || hovered == column ? Color.primary : Color.secondary)
            .frame(width: width, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = column } else if hovered == column { hovered = nil }
        }
        .help(instruction)
        .accessibilityLabel(column.rawValue)
        .accessibilityValue(selected ? (sort.ascending ? "Ascending" : "Descending") : "Unsorted")
        .accessibilityHint(instruction)
    }
}
