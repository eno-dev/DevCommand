import SwiftUI
import Charts

private func size(_ bytes: Int64) -> String { ToolsService.formatBytes(bytes) }

struct DiskShortcut: View {
    @ObservedObject private var monitor = StorageMonitor.shared
    @Environment(\.controlActiveState) private var state
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            if let free = monitor.free {
                Label(size(free) + " free", systemImage: "internaldrive")
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(monitor.policy.alert(free: free, used: 0)?.tint ?? Color.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.chip, in: Capsule())
            }
        }
        .buttonStyle(.plain).help("Review storage")
        .onChange(of: state, initial: true) { _, _ in monitor.free = StorageSafety.free }
    }
}

struct StorageView: View {
    @ObservedObject private var monitor = StorageMonitor.shared
    @ObservedObject private var scanner = WorktreeScanner.shared
    @ObservedObject private var settings = SettingsStore.shared
    @Binding var page: String
    private var pages: [String] {
        settings.sectionEnabled(.worktrees) ? ["Overview", "Installs", "Rules"] : ["Overview", "Installs", "Git", "Rules"]
    }
    @State private var checkout: WorktreeStatus?
    @State private var query = ""
    @PanelFilters private var filters
    @State private var selected = Set<String>()
    @State private var installs: [WorktreeStatus] = []
    @State private var reviewed: [ToolsService.CacheUsage] = []
    @State private var confirm = false
    @State private var automatic = false

    private var busy: Bool { scanner.isBusy || monitor.processing }
    private var rows: [WorktreeStatus] {
        let source = filters.storageAgent
        let resultsOnly = filters.eligibleOnly
        return scanner.worktrees.filter {
            (source == .all || $0.agent == source.rawValue) && (!resultsOnly || $0.canTrim)
                && (query.isEmpty || ($0.id + " " + $0.repoName + " " + ($0.entry.branch ?? "")).localizedCaseInsensitiveContains(query))
        }.sorted { a, b in
            let left = resultsOnly ? a.dependencies.bytes : a.bytes ?? -1
            let right = resultsOnly ? b.dependencies.bytes : b.bytes ?? -1
            return left == right ? a.id < b.id : left > right
        }
    }
    private var used: Int64 { scanner.worktrees.reduce(0) { $0 + ($1.bytes ?? 0) } }


    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Storage", selection: $page) {
                    ForEach(pages, id: \.self) { Text($0) }
                }.labelsHidden().pickerStyle(.segmented)
                if busy { ProgressView().controlSize(.small) }
                if page != "Git", scanner.scannedAt != nil || page != "Overview" {
                    Button("Scan") { Task { await monitor.scan() } }
                        .keyboardShortcut("r").disabled(busy).help("Read-only storage scan (⌘R)")
                }
            }.padding(.horizontal, Theme.gutter).padding(.vertical, 10)
            if let message = monitor.message {
                InlineBanner(text: message) { monitor.message = nil }
            }
            if page != "Git", let banner = scanner.banner {
                InlineBanner(text: banner) { scanner.banner = nil }
            }
            if page == "Git" { WorktreesView() }
            else {
                if busy { Text(progress).font(.caption).foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        switch page {
                        case "Rules": rules.disabled(busy)
                        case "Installs": environments
                        default: overview
                        }
                    }.padding(.horizontal, Theme.gutter).padding(.vertical, 8)
                }
            }
        }
        .confirmationDialog("Remove this merged checkout permanently?", isPresented: Binding(
            get: { checkout != nil }, set: { if !$0 { checkout = nil } }), titleVisibility: .visible, presenting: checkout) { row in
            Button("Remove checkout and keep branch", role: .destructive) { Task { await scanner.remove(row, deletingBranch: false) } }
            Button("Cancel", role: .cancel) {}
        } message: { row in Text(verbatim: row.id + "\n" + (row.bytes.map(size) ?? "Size unavailable") +
            " · Clean and merged into " + (row.defaultBranch ?? "the default branch") +
            ". This bypasses Trash. Recreate the checkout from its branch or merged commit. DevCommand rechecks it before removal.") }
        .onChange(of: pages) { _, available in
            if !available.contains(page) { page = "Overview" }
        }
        .onChange(of: scanner.scannedAt) { _, _ in resetReview() }
        .onChange(of: page) { _, _ in resetReview() }
        .sheet(isPresented: $confirm) {
            StorageReview(installs: installs, caches: installs.isEmpty ? reviewed : [], busy: busy,
                          cancel: { confirm = false }) {
                guard !busy else { return }
                let targets = installs, caches = reviewed
                resetReview()
                Task {
                    if targets.isEmpty { await monitor.review(caches) }
                    else { await scanner.trim(targets) }
                }
            }
        }
    }

    private func resetReview() {
        confirm = false
        checkout = nil
        selected.removeAll()
        installs = []
        reviewed = []
    }

    private var progress: String {
        switch scanner.phase {
        case .finding: return "Finding Git repositories…"
        case .checking(let n, let total): return "Checking changes and dependencies · \(n) of \(total)"
        case .measuring(let n, let total): return "Measuring worktrees · \(n) of \(total)"
        case .removing(let n, let total): return "Removing · \(n) of \(total)"
        case .idle: return "Checking storage…"
        }
    }

    @ViewBuilder private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(monitor.free.map(size) ?? "—").font(.system(size: 29, weight: .semibold, design: .rounded))
                Text("available").foregroundStyle(.secondary)
                Spacer()
                if let warning = monitor.policy.alert(free: monitor.free, used: used, growth: monitor.growthBytes) {
                    Label(warning.rawValue, systemImage: "exclamationmark.triangle").foregroundStyle(warning.tint).font(.caption)
                }
            }
            if let free = monitor.free {
                GeometryReader { geo in
                    Capsule().fill(Theme.chip).overlay(alignment: .leading) {
                        Capsule().fill(Theme.accent)
                            .frame(width: geo.size.width * min(Double(free) / (Double(monitor.policy.low) * 1e9), 1))
                    }
                }.frame(height: 7)
                Text("Free space toward your \(monitor.policy.low) GB target").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(14).background(Theme.chip.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
        if let date = scanner.scannedAt {
            HStack {
                Text("\(scanner.worktrees.count) worktrees").font(.headline)
                Spacer()
                Text(date, style: .relative).font(.caption)
                Text("ago").font(.caption)
            }
            StorageSummary(rows: scanner.worktrees, caches: monitor.caches, growth: monitor.growthBytes,
                           skipped: monitor.skipped.count + scanner.skipped, duplicates: scanner.duplicates)
            StorageBreakdown(rows: scanner.worktrees, caches: monitor.caches) { hint in
                guard !busy else { return }
                switch hint.kind {
                case .checkout: checkout = scanner.bulkRemovable.first { $0.id == hint.id }
                case .install:
                    installs = scanner.worktrees.filter { $0.id == hint.id && $0.canTrim }
                    confirm = !installs.isEmpty
                case .build, .download:
                    installs = []
                    reviewed = monitor.caches.filter { $0.path == hint.id && $0.blocked == nil }
                    confirm = !reviewed.isEmpty
                }
            }.disabled(busy)
            Text("Review only. Shared APFS blocks can reduce actual savings. Symlink targets are excluded.")
                .font(.caption).foregroundStyle(.secondary)
            Button { page = "Installs" } label: {
                HStack {
                    Label("Review installations", systemImage: "shippingbox")
                    Spacer()
                    Text("\(scanner.worktrees.filter(\.canTrim).count) eligible")
                    Image(systemName: "chevron.right")
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Theme.action)
            if !scanner.missing.isEmpty {
                DisclosureGroup("Missing worktree folders (\(scanner.missing.count))") {
                    ForEach(scanner.missing, id: \.self) { path in
                        Text(verbatim: path).font(.caption).textSelection(.enabled)
                    }
                    Text("Git metadata only. Check disconnected drives before pruning manually.").font(.caption)
                }
            }
            Divider()
            HStack {
                Text("Builds and caches").font(.headline)
                Spacer()
                let picked = monitor.caches.filter { $0.blocked == nil && selected.contains($0.path) }
                Button(picked.isEmpty ? "Review" : "Review " + size(picked.reduce(0) { $0 + $1.bytes })) {
                    reviewed = picked
                    installs = []
                    confirm = true
                }.disabled(busy || picked.isEmpty)
            }
            let eligible = monitor.caches.filter { $0.blocked == nil }
            if eligible.isEmpty { Text("No eligible builds or caches.").font(.caption).foregroundStyle(.secondary) }
            ForEach(eligible, id: \.path) { cache in
                HStack {
                    Toggle(cache.name, isOn: selection(cache.path)).disabled(busy)
                    Spacer()
                    Text(size(cache.bytes)).font(Theme.mono(11))
                    reveal(cache.path)
                }.help(cache.path)
            }
            let protected = monitor.caches.filter { $0.blocked != nil }
            if !protected.isEmpty {
                DisclosureGroup("Protected locations (\(protected.count))") {
                    ForEach(protected, id: \.path) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: item.name).lineLimit(1).truncationMode(.middle)
                                Text(item.blocked ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(size(item.bytes)).font(Theme.mono(11))
                            reveal(item.path)
                        }.padding(.vertical, 3).help(item.path)
                    }
                }
            }
            if !monitor.skipped.isEmpty {
                DisclosureGroup("Unavailable locations (\(monitor.skipped.count))") {
                    Text(monitor.skipped.joined(separator: " · ")).font(.caption).textSelection(.enabled)
                }
            }
        } else if !busy {
            EmptyStateView(icon: "externaldrive.fill", title: "Where is the space going?",
                           subtitle: "Measure Claude, Codex and Git worktrees across your project folders. Scanning leaves files untouched.") {
                Button { Task { await monitor.scan() } } label: {
                    Label("Scan storage", systemImage: "magnifyingglass")
                        .font(.body.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 8)
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).keyboardShortcut("r").padding(.top, 6)
            }.frame(minHeight: 160)
        }
        if !monitor.history.isEmpty {
            Divider()
            Text("Measured worktree usage").font(.headline)
            Chart(monitor.history.filter { $0.complete != false }.reversed()) { point in
                LineMark(x: .value("Time", point.date), y: .value("GB", Double(point.worktrees) / 1e9))
                    .symbol(.circle).foregroundStyle(Theme.accent)
            }.frame(height: 90)
            ForEach(monitor.history.prefix(5)) { point in
                HStack {
                    Text(point.date.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                    Text((point.complete == false ? "Partial · " : "") + size(point.worktrees) + " · " + (point.free.map(size) ?? "—") + " free")
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func selection(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { on in
            if on { selected.insert(id) } else { selected.remove(id) }
        })
    }

    private func reveal(_ path: String) -> some View {
        Button { Task { await Launch.reveal(path) } } label: { Image(systemName: "folder") }
            .buttonStyle(.plain).help("Reveal in Finder")
    }

    @ViewBuilder private var environments: some View {
        HStack {
            TextField("Search repository, branch or path", text: $query).textFieldStyle(.roundedBorder)
            Picker("Agent", selection: $filters.storageAgent) {
                ForEach(StorageAgentFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 100)
        }
        let visible = rows
        let picked = visible.filter { selected.contains($0.id) && $0.canTrim }
        HStack {
            Toggle("Eligible only", isOn: $filters.eligibleOnly)
            Spacer()
            Text("\(visible.count) results").font(.caption).foregroundStyle(.secondary)
            Button(picked.isEmpty ? "Review" : "Review " + size(picked.reduce(0) { $0 + $1.dependencies.bytes })) {
                installs = picked
                confirm = true
            }.disabled(busy || picked.isEmpty)
        }
        if visible.isEmpty { Text("No matching worktrees. Check your filters or run Scan.").foregroundStyle(.secondary) }
        ForEach(visible) { row in
            HStack(spacing: 9) {
                Toggle("Select install", isOn: selection(row.id)).labelsHidden().disabled(!row.canTrim || busy)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: row.displayLocation).font(Theme.rowTitle).lineLimit(1).truncationMode(.middle)
                    Text(row.agent + " · " + row.reason).font(.caption).foregroundStyle(.secondary)
                    if let footprint = row.footprint, !footprint.details.isEmpty {
                        Text(footprint.details).font(.caption).foregroundStyle(.secondary)
                    }
                    if let branch = row.entry.branch { BranchTag(name: branch) }
                    if let date = row.modified, (row.canTrim || WorktreeService.isBulkRemovable(row)),
                       -date.timeIntervalSinceNow >= Double(row.canTrim ? monitor.policy.dependencyDays : monitor.policy.mergedDays) * 86400 {
                        Text("Review due · folder modified \(date.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }.help(row.id)
                Spacer()
                VStack(alignment: .trailing) {
                    Text(row.bytes.map(size) ?? "—").font(Theme.mono(11))
                    if row.dependencies.bytes > 0 { Text(size(row.dependencies.bytes) + " npm").font(.caption).foregroundStyle(.secondary) }
                }
                Button { scanner.togglePin(row.id); selected.remove(row.id) } label: {
                    Image(systemName: row.pinned ? "pin.fill" : "pin")
                }.buttonStyle(.plain).disabled(busy).help(row.pinned ? "Unpin" : "Protect in DevCommand")
                reveal(row.id)
            }
            Divider()
        }
    }

    @ViewBuilder private var rules: some View {
        Label("Storage limits", systemImage: "internaldrive").font(.headline)
        VStack(spacing: 10) {
        Stepper("Low space · \(monitor.policy.low) GB", value: $monitor.policy.low, in: monitor.policy.critical + 1...1000)
        Stepper("Critical · \(monitor.policy.critical) GB", value: $monitor.policy.critical, in: 1...monitor.policy.low - 1)
        Stepper("Worktree budget · \(monitor.policy.budget) GB", value: $monitor.policy.budget, in: 1...2000)
        Stepper("Daily worktree growth · \(monitor.policy.dailyLimitGB) GB", value: $monitor.policy.dailyLimitGB, in: 1...2000)
        }.disabled(busy).padding(12).background(Theme.chip.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        Label("Review reminders", systemImage: "calendar").font(.headline)
        Stepper("Review installs after \(monitor.policy.dependencyDays) days", value: $monitor.policy.dependencyDays, in: 1...180)
        Stepper("Review merged folders after \(monitor.policy.mergedDays) days", value: $monitor.policy.mergedDays, in: 1...180)
        Text("Folder modification dates flag items for review only. Source and branches always require confirmation.").font(.caption).foregroundStyle(.secondary)
        Divider()
        Label("Automation", systemImage: "clock").font(.headline)
        Picker("Scan while running", selection: $monitor.policy.interval) {
            Text("Manual only").tag(0)
            Text("Every 6 hours").tag(6)
            Text("Daily").tag(24)
            Text("Weekly").tag(168)
        }
        Toggle("Notify me when a limit is crossed", isOn: Binding(get: { monitor.policy.notifications }, set: { on in
            if on { Task { await monitor.authorize() } } else { monitor.policy.notifications = false }
        }))
        Toggle("Clear npm downloads on critical scheduled scans", isOn: Binding(get: { monitor.policy.automatic }, set: { on in
            if on { automatic = true } else { monitor.policy.automatic = false }
        })).disabled(monitor.policy.interval == 0)
        .confirmationDialog("Allow permanent deletion of ~/.npm/_cacache when free space is critical?",
                            isPresented: $automatic, titleVisibility: .visible) {
            Button("Enable automatic npm cleanup", role: .destructive) { monitor.policy.automatic = true }
            Button("Cancel", role: .cancel) {}
        }
        Divider()
        Text("Claude Code & Codex setup").font(.headline)
        if let helper = Bundle.main.url(forResource: "worktree-setup", withExtension: "cjs")?.path {
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Review package.json and package-lock.json. Run the trust command in the main checkout’s package folder. Changes require approval again.")
                HStack {
                    Button("Copy trust command") { copySetup(helper.singleQuoted + " --trust") }
                    Button("Copy revoke command") { copySetup(helper.singleQuoted + " --revoke") }
                }
                Text("2. Add setup to your agent for new worktrees. Matching packages use verified APFS copies or npm ci with scripts disabled.")
                HStack {
                    Button("Copy Codex setup") { copySetup(helper.singleQuoted) }
                    Button("Copy Claude hook") {
                        let hook = ["hooks": ["SessionStart": [["matcher": "startup",
                            "hooks": [["type": "command", "command": helper.singleQuoted + " --claude-session", "timeout": 600]]]]]]
                        if let data = try? JSONSerialization.data(withJSONObject: hook, options: [.prettyPrinted, .withoutEscapingSlashes]) {
                            copySetup(String(decoding: data, as: UTF8.self))
                        }
                    }
                }
                Text("Existing installs stay untouched. Unsupported packages are skipped.")
            }.font(.caption).foregroundStyle(.secondary).controlSize(.small)
        } else {
            Text("Install the bundled app to copy setup commands.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func copySetup(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        monitor.message = "Copied to clipboard. No project settings changed."
    }
}
