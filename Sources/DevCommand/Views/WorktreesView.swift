import SwiftUI
import AppKit

/// Runs the worktree check in the background and keeps the results for the life of the app, so
/// they survive switching panels and closing the popover. Nothing is scanned until asked: sizing
/// every worktree with `du` takes tens of seconds.
@MainActor
final class WorktreeScanner: ObservableObject {
    static let shared = WorktreeScanner()

    enum Phase: Equatable {
        case idle
        case finding                            // walking the dev folders for repositories
        case checking(done: Int, total: Int)    // git: status, merge checks
        case measuring(done: Int, total: Int)   // du
        case removing(done: Int, total: Int)    // Remove All, one worktree at a time
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var worktrees: [WorktreeStatus] = []
    @Published private(set) var skipped = 0
    @Published private(set) var duplicates = 0
    @Published private(set) var missing: [String] = []
    @Published private(set) var branches: [MergedBranch] = []
    @Published private(set) var scannedAt: Date?
    @Published private(set) var working: Set<String> = []   // ids with a removal in flight
    @Published var banner: String?
    @Published private(set) var toast: String?

    var isBusy: Bool { phase != .idle || !working.isEmpty }

    /// What Remove All would take: the safe group minus anything in use or locked.
    var bulkRemovable: [WorktreeStatus] { worktrees(in: .safe).filter(WorktreeService.isBulkRemovable) }

    /// Biggest first; rows still being measured go last.
    func worktrees(in group: WorktreeGroup) -> [WorktreeStatus] {
        worktrees.filter { $0.group == group }.sorted {
            let (a, b) = ($0.bytes ?? -1, $1.bytes ?? -1)
            return a != b ? a > b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func bytes(in group: WorktreeGroup) -> Int64 {
        worktrees.filter { $0.group == group }.reduce(0) { $0 + ($1.bytes ?? 0) }
    }

    func scan(roots: [String], verifyGitHub: Bool = false, busyPaths: [String]? = nil) async {
        guard !isBusy else { return }
        phase = .finding
        banner = nil
        let repoPaths = await Task.detached { WorktreeService.findRepositories(in: roots) }.value
        // Before any git runs, so the scan's own processes don't show up as "in use".
        let busy: [String]
        if let busyPaths { busy = busyPaths } else { busy = await WorktreeService.pathsInUse() }

        var repos: [WorktreeService.Repository] = []
        await forEach(repoPaths, limit: 6) { await WorktreeService.repository(at: $0) } receive: { repos.append($1) }

        missing = repos.flatMap(\.missing).sorted()
        let repositories = repos
        let plan = await Task.detached { CheckoutPlan(repositories) }.value
        skipped = plan.skipped + roots.filter { DirectoryKey($0) == nil }.count
        duplicates = plan.duplicates
        let jobs = plan.jobs
        phase = .checking(done: 0, total: jobs.count)
        var found: [WorktreeStatus] = []
        await forEach(jobs, limit: 6) { job in
            await WorktreeService.status(of: job.entry, in: job.repo, busyPaths: busy, verifyGitHub: verifyGitHub)
        } receive: { _, status in
            var item = status
            if plan.protected.contains(item.id) { item.protectedFiles = true }
            found.append(item)
            self.phase = .checking(done: found.count, total: jobs.count)
        }
        if busy.isEmpty { banner = "Could not verify running processes. Cleanup is blocked." }
        worktrees = found
        branches = repos.flatMap(\.mergedBranches).sorted {
            ($0.lastCommit ?? .distantPast) > ($1.lastCommit ?? .distantPast)
        }

        phase = .measuring(done: 0, total: found.count)
        var measured = 0
        await forEach(found.map(\.entry.path), limit: 3) { await TreeFootprint.measure($0) } receive: { index, footprint in
            let item = found[index]
            if let footprint, footprint.total >= item.dependencies.bytes, item.directoryKey != nil,
               item.directoryKey == DirectoryKey(item.id) {
                self.worktrees[index].bytes = footprint.total
                self.worktrees[index].footprint = footprint
            } else {
                self.worktrees[index].measurementFailed = true
            }
            measured += 1
            self.phase = .measuring(done: measured, total: found.count)
        }
        scannedAt = Date()
        phase = .idle
    }

    func trim(_ targets: [WorktreeStatus]) async {
        guard !isBusy, !targets.isEmpty else { return }
        var moved = 0
        working.formUnion(targets.map(\.id))
        for target in targets {
            do {
                try await StorageSafety.trim(target)
                moved += 1
                if let index = worktrees.firstIndex(where: { $0.id == target.id }) {
                    worktrees[index].dependencies = .absent
                    let footprint = await TreeFootprint.measure(target.id)
                    worktrees[index].footprint = footprint
                    worktrees[index].bytes = footprint?.total
                    worktrees[index].measurementFailed = footprint == nil
                }
            } catch { /* Keep changed, active and inaccessible paths. */ }
            working.remove(target.id)
        }
        banner = "Moved \(moved) of \(targets.count) installs to Trash. Kept changed or inaccessible folders. Space returns when Trash is emptied."
    }

    func togglePin(_ path: String) {
        StoragePins.toggle(path)
        objectWillChange.send()
    }

    /// What one removal came to.
    private enum Outcome {
        case removed(branchKept: String?)   // branchKept: why git kept the branch
        case changed(WorktreeGroup)                        // no longer safe: kept, row moved
        case gone                                          // already removed elsewhere
        case refused(String)                               // git said no
    }

    func remove(_ worktree: WorktreeStatus, deletingBranch: Bool) async {
        guard !isBusy else { return }
        working.insert(worktree.id)
        defer { working.remove(worktree.id) }
        let busy = await WorktreeService.pathsInUse()
        let before = StorageSafety.free
        switch await removeIfStillSafe(worktree, deletingBranch: deletingBranch, busyPaths: busy) {
        case .removed(let branchKept):
            if let branchKept { report("Removed the worktree, but git kept its branch: \(branchKept)") }
            StorageMonitor.shared.free = StorageSafety.free
            show(StorageSafety.change(since: before))
        case .changed(let group):
            report("Kept \(worktree.name): it changed since the check and is under “\(group.title)” now.")
        case .gone:
            show("\(worktree.name) was already gone")
        case .refused(let reason):
            report("Couldn't remove \(worktree.name): \(reason)")
        }
    }

    /// Removes everything `bulkRemovable` lists, one at a time, re-checking each just before it
    /// goes. Rows disappear as they're removed; a banner sums up anything that was kept.
    func removeAll(_ targets: [WorktreeStatus], deletingBranches: Bool) async {
        guard !isBusy else { return }
        guard !targets.isEmpty else { return }
        banner = nil
        working.formUnion(targets.map(\.id))
        phase = .removing(done: 0, total: targets.count)
        let busy = await WorktreeService.pathsInUse()

        let before = StorageSafety.free
        var removed = 0, gone = 0, branchesKept = 0
        var changed: [String] = [], refused: [String] = []
        for (index, target) in targets.enumerated() {
            switch await removeIfStillSafe(target, deletingBranch: deletingBranches, busyPaths: busy) {
            case .removed(let branchKept):
                removed += 1
                if branchKept != nil { branchesKept += 1 }
            case .changed: changed.append(target.name)
            case .gone: gone += 1
            case .refused: refused.append(target.name)
            }
            working.remove(target.id)
            phase = .removing(done: index + 1, total: targets.count)
        }
        phase = .idle
        StorageMonitor.shared.free = StorageSafety.free
        show(StorageSafety.change(since: before))
        // Stays until dismissed: it's the only record of what was kept and why.
        banner = Self.bulkSummary(total: targets.count, removed: removed, changed: changed,
                                  gone: gone, refused: refused, branchesKept: branchesKept)
    }

    /// Re-check, then remove. A worktree that stopped being safe since the scan (a new commit, a
    /// new file, or a session now working in it) is kept and its row updated.
    private func removeIfStillSafe(_ worktree: WorktreeStatus, deletingBranch: Bool,
                                   busyPaths: [String]) async -> Outcome {
        guard let fresh = await WorktreeService.recheck(worktree, busyPaths: busyPaths) else {
            if FileManager.default.fileExists(atPath: worktree.id) {
                return .refused("The checkout or its Git registration changed. Scan again.")
            }
            worktrees.removeAll { $0.id == worktree.id }
            return .gone
        }
        let stillSafe = WorktreeService.isBulkRemovable(worktree) && !worktree.measurementFailed &&
            worktree.directoryKey != nil && fresh.directoryKey == worktree.directoryKey &&
            fresh.entry == worktree.entry && fresh.directoryID == worktree.directoryID && WorktreeService.isBulkRemovable(fresh)
        guard stillSafe else {
            if let row = worktrees.firstIndex(where: { $0.id == worktree.id }) { worktrees[row] = fresh }
            return .changed(fresh.group)
        }
        let result = await WorktreeService.remove(fresh)
        guard result.ok else { return .refused(result.briefError) }
        worktrees.removeAll { $0.id == worktree.id }

        var branchKept: String?
        if deletingBranch, let branch = fresh.deletableBranch {
            let deleted = await WorktreeService.deleteBranch(branch, in: fresh.repoPath, defaultBranch: fresh.defaultBranch,
                                                             currentBranch: fresh.currentBranch)
            if !deleted.ok { branchKept = deleted.briefError }
        }
        return .removed(branchKept: branchKept)
    }

    /// The banner after Remove All: nil when everything went and every branch was deleted.
    nonisolated static func bulkSummary(total: Int, removed: Int, changed: [String], gone: Int,
                                        refused: [String], branchesKept: Int) -> String? {
        func names(_ list: [String]) -> String {
            list.count <= 3 ? list.joined(separator: ", ") : list.prefix(3).joined(separator: ", ") + " and \(list.count - 3) more"
        }
        var parts: [String] = []
        if !changed.isEmpty { parts.append("Kept \(changed.count) that changed since the check (\(names(changed)))") }
        if !refused.isEmpty { parts.append("git refused \(refused.count) (\(names(refused)))") }
        if gone > 0 { parts.append(gone == 1 ? "1 was already gone" : "\(gone) were already gone") }
        if branchesKept > 0 {
            parts.append("git kept \(branchesKept) \(branchesKept == 1 ? "branch" : "branches") it doesn't see as merged")
        }
        guard !parts.isEmpty else { return nil }
        return "Removed \(removed) of \(total). " + parts.joined(separator: ". ") + "."
    }

    func delete(_ branch: MergedBranch) async {
        guard !isBusy else { return }
        working.insert(branch.id)
        defer { working.remove(branch.id) }
        let result = await WorktreeService.deleteBranch(branch.name, in: branch.repoPath,
                                                        defaultBranch: branch.defaultBranch, currentBranch: nil)
        guard result.ok else { return report("git kept \(branch.name): \(result.briefError)") }
        branches.removeAll { $0.id == branch.id }
        show("Deleted \(branch.name)")
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Runs `work` over `items` with at most `limit` at once, handing each result (with the
    /// item's index) to `receive` on the main actor as it lands.
    private func forEach<Item: Sendable, Result: Sendable>(
        _ items: [Item], limit: Int,
        _ work: @escaping @Sendable (Item) async -> Result,
        receive: (Int, Result) -> Void
    ) async {
        await withTaskGroup(of: (Int, Result).self) { group in
            var next = items.startIndex
            func startNext() {
                guard next < items.endIndex else { return }
                let index = next, item = items[index]
                next += 1
                group.addTask { (index, await work(item)) }
            }
            for _ in 0..<limit { startNext() }
            while let (index, result) = await group.next() {
                receive(index, result)
                startNext()
            }
        }
    }

    /// Show a dismissable error, auto-clearing after a few seconds so it doesn't linger.
    private func report(_ message: String) {
        banner = message
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if banner == message { banner = nil }
        }
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toast == message { toast = nil }
        }
    }
}

/// Worktrees under the dev folders, sorted into the ones you're done with and the ones still
/// holding work, plus merged branches left behind. Scans only on demand.
struct WorktreesView: View {
    @ObservedObject private var scanner = WorktreeScanner.shared
    @State private var verifyingGitHub = false
    @ObservedObject private var monitor = StorageMonitor.shared
    @State private var showingBranches = false
    @State private var confirmingRemoveAll = false
    @State private var approved: [WorktreeStatus] = []

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let banner = scanner.banner {
                InlineBanner(text: banner) { scanner.banner = nil }
                Divider()
            }
            content
        }
        .overlay(alignment: .bottom) { Toast(text: scanner.toast) }
    }

    private func scan() {
        Task { await StorageMonitor.shared.scan() }
    }

    private var header: some View {
        HStack(spacing: Theme.s8) {
            Group {
                switch scanner.phase {
                case .idle:
                    if let scannedAt = scanner.scannedAt {
                        Text(verbatim: "\(scanner.worktrees.count) worktrees · checked \(scannedAt.formatted(.relative(presentation: .named)))")
                    } else {
                        Text("Not checked yet")
                    }
                case .finding:
                    progress("Finding repositories…", done: 0, total: 0)
                case .checking(let done, let total):
                    progress("Checking \(done) of \(total)…", done: done, total: total)
                case .measuring(let done, let total):
                    progress("Measuring \(done) of \(total)…", done: done, total: total)
                case .removing(let done, let total):
                    progress("Removing \(done) of \(total)…", done: done, total: total)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if WorktreeService.gh != nil {
                Button("Check GitHub…") { verifyingGitHub = true }
                    .controlSize(.small).disabled(scanner.isBusy || monitor.processing)
                    .confirmationDialog("Check merged pull requests on GitHub this time?",
                                        isPresented: $verifyingGitHub, titleVisibility: .visible) {
                        Button("Check GitHub once") { Task { await monitor.scan(verifyGitHub: true) } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("GitHub CLI will send repository and branch names for unresolved merges. Ordinary scans stay local. A merged PR alone never permits cleanup.")
                    }
            }
            Button { scan() } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 11))
            }
            .buttonStyle(SubtleIconButtonStyle()).help("Check again (⌘R)")
            .keyboardShortcut("r", modifiers: .command)
            .disabled(scanner.isBusy || monitor.processing)
        }
        .padding(.horizontal, Theme.gutter).padding(.vertical, Theme.s8)
    }

    private func progress(_ label: String, done: Int, total: Int) -> some View {
        HStack(spacing: Theme.s8) {
            if total > 0 {
                ProgressView(value: Double(done), total: Double(total)).frame(width: 80)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(label).monospacedDigit()
        }
    }

    @ViewBuilder
    private var content: some View {
        if scanner.worktrees.isEmpty && scanner.branches.isEmpty {
            if scanner.isBusy {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if scanner.scannedAt == nil {
                EmptyStateView(icon: "arrow.triangle.branch", title: "Find worktrees you're done with",
                               subtitle: "Checks every git worktree under your dev folders for work that's already in the default branch, and how much space each one takes. It takes a little while.") {
                    Button("Check Worktrees") { scan() }.controlSize(.small)
                }
            } else {
                EmptyStateView(icon: "checkmark.seal", title: "No worktrees",
                               subtitle: "Nothing besides the main checkouts under your dev folders.")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(WorktreeGroup.allCases, id: \.self) { group in
                        let rows = scanner.worktrees(in: group)
                        if !rows.isEmpty {
                            if group == .safe { safeHeader(count: rows.count) } else { SectionLabel(sectionTitle(group, count: rows.count)) }
                            ForEach(rows) { worktree in
                                WorktreeRow(worktree: worktree, scanner: scanner)
                                Divider()
                            }
                        }
                    }
                    if !scanner.branches.isEmpty { branchSection }
                }
            }
        }
    }

    private func sectionTitle(_ group: WorktreeGroup, count: Int) -> String {
        let title = "\(group.title) · \(count)"
        guard group == .safe else { return title }
        let total = WorktreeScanner.format(scanner.bulkRemovable.reduce(0) { $0 + ($1.bytes ?? 0) })
        if case .measuring = scanner.phase { return "\(title) · \(total) so far" }
        return "\(title) · \(total)"
    }

    /// The safe group's label, plus Remove All once the check (sizes included) has finished.
    @ViewBuilder
    private func safeHeader(count: Int) -> some View {
        let targets = scanner.bulkRemovable
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            SectionLabel(sectionTitle(.safe, count: count))
            if !scanner.isBusy, !targets.isEmpty {
                // "All" only when it is all; otherwise say how many, so the in-use ones left out
                // aren't a surprise.
                Button(targets.count == count ? "Remove All…" : "Remove \(targets.count)…") { approved = targets; confirmingRemoveAll = true }
                    .buttonStyle(.borderless).font(.caption)
                    .padding(.trailing, Theme.gutter).padding(.bottom, Theme.s4)
                    .help("Remove the merged, clean worktrees nothing is using")
            }
        }
        .confirmationDialog("Remove \(Self.worktrees(approved.count))?", isPresented: $confirmingRemoveAll) {
            Button("Remove \(Self.worktrees(approved.count, capitalized: true))", role: .destructive) {
                Task { await scanner.removeAll(approved, deletingBranches: false) }
            }
            if approved.contains(where: { $0.deletableBranch != nil }) {
                Button("Remove \(Self.worktrees(approved.count, capitalized: true)) & Branches", role: .destructive) {
                    Task { await scanner.removeAll(approved, deletingBranches: true) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: removeAllMessage(approved))
        }
    }

    /// "1 worktree", "4 worktrees" (or "Worktrees" for a button title).
    static func worktrees(_ count: Int, capitalized: Bool = false) -> String {
        "\(count) \(capitalized ? "Worktree" : "worktree")\(count == 1 ? "" : "s")"
    }

    private func removeAllMessage(_ targets: [WorktreeStatus]) -> String {
        let bytes = targets.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        let perRepo = Dictionary(grouping: targets, by: \.repoName)
            .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
            .map { "\($0.key) \($0.value.count)" }
            .joined(separator: " · ")
        var lines = ["Measured \(WorktreeScanner.format(bytes)): \(perRepo).",
                     targets.count == 1
                        ? "Its work is in its repository's default branch and it has no uncommitted files."
                        : "Every one has its work in its repository's default branch and no uncommitted files."]
        lines.append(targets.map(\.id).joined(separator: "\n"))
        let skipped = scanner.worktrees(in: .safe).count - targets.count
        if skipped > 0 {
            lines.append("Keeps \(skipped) protected or unverified worktrees.")
        }
        lines.append("Bypasses Trash. Recreate checkouts from the retained branches or merged commits. Each folder is checked again.")
        return lines.joined(separator: "\n\n")
    }

    /// Merged branches no worktree uses: collapsed by default, since there can be dozens.
    @ViewBuilder
    private var branchSection: some View {
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            SectionLabel("Merged branches · \(scanner.branches.count)")
            Button(showingBranches ? "Hide" : "Show") { showingBranches.toggle() }
                .buttonStyle(.borderless).font(.caption)
                .padding(.trailing, Theme.gutter).padding(.bottom, Theme.s4)
        }
        if showingBranches {
            ForEach(scanner.branches) { branch in
                MergedBranchRow(branch: branch, scanner: scanner)
                Divider()
            }
        }
    }
}

private struct WorktreeRow: View {
    let worktree: WorktreeStatus
    @ObservedObject var scanner: WorktreeScanner
    @State private var hovering = false
    @State private var confirming = false

    var body: some View {
        HStack(spacing: Theme.s10) {
            Image(systemName: "arrow.triangle.branch").frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: worktree.name).font(Theme.rowTitle).lineLimit(1).truncationMode(.middle)
                HStack(spacing: Theme.s4) {
                    HStack(spacing: 0) {
                        Text(verbatim: worktree.repoName).lineLimit(1)
                        Text(verbatim: details).lineLimit(1).fixedSize()
                    }
                    .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                    ForEach(tags, id: \.text) { Pill($0.text, color: $0.color).layoutPriority(1).help($0.help) }
                }
                if let branch = shownBranch { BranchTag(name: branch) }
            }
            .help(worktree.entry.path)
            Spacer(minLength: Theme.s8)
            size
            if WorktreeService.isBulkRemovable(worktree) { removeControl }
        }
        .rowInsets()
        .background(hovering ? Theme.rowHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contextMenu { menu }
        .confirmationDialog("Remove “\(worktree.name)”?", isPresented: $confirming) {
            Button("Remove Worktree", role: .destructive) {
                Task { await scanner.remove(worktree, deletingBranch: false) }
            }
            if let branch = worktree.deletableBranch {
                Button("Remove Worktree & Delete \(branch)", role: .destructive) {
                    Task { await scanner.remove(worktree, deletingBranch: true) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: confirmation)
        }
    }

    /// " · detached · 3 days ago", after the repository name. The name gives way first when the
    /// tags need the room.
    private var details: String {
        var parts: [String] = []
        if worktree.entry.branch == nil { parts.append("detached") }
        if let date = worktree.lastCommit { parts.append(date.formatted(Self.age)) }
        return parts.map { " · " + $0 }.joined()
    }

    static let age = Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated)

    /// The branch gets a line of its own, except when the folder already says it, as it does for
    /// Claude Code's `claude/<folder>` worktrees.
    private var shownBranch: String? {
        guard let branch = worktree.entry.branch, !branch.hasSuffix(worktree.name) else { return nil }
        return branch
    }

    private var tags: [(text: String, color: Color, help: String)] {
        var tags: [(text: String, color: Color, help: String)] = []
        if worktree.inUse {
            tags.append(("In use", Theme.accent, "A terminal or Claude Code session is working in this folder"))
        }
        if worktree.entry.isLocked { tags.append(("Locked", .secondary, "git won't remove a locked worktree")) }
        if !worktree.inUse && !worktree.entry.isLocked && worktree.group == .safe && !WorktreeService.isBulkRemovable(worktree) {
            tags.append(("Protected", .secondary, worktree.reason))
        }
        switch worktree.merge {
        case .merged(.patchEquivalent):
            tags.append(("Rebased", .secondary, "Every change is in the default branch, rebased or cherry-picked"))
        case .merged(.pullRequest(let number)):
            tags.append(("PR #\(number)", .secondary, "Squash-merged on GitHub"))
        case .unmerged(let commits, let prChecked):
            tags.append(("\(commits) unmerged", .secondary, prChecked
                         ? "Commits that aren't in the default branch"
                         : "Commits that aren't in the default branch. No GitHub pull request info, so a squash merge can't be confirmed"))
        case .unknown:
            tags.append(("No default branch", .secondary, "Nothing to compare against"))
        case .merged(.contained):
            break
        }
        switch worktree.uncommitted {
        case .some(0): break
        case .some(let count): tags.append(("\(count) changed", .secondary, "Modified or untracked files"))
        case .none: tags.append(("Status unknown", .secondary, "git status failed here"))
        }
        return tags
    }

    @ViewBuilder
    private var size: some View {
        if let bytes = worktree.bytes {
            Text(verbatim: WorktreeScanner.format(bytes)).font(Theme.mono(11)).foregroundStyle(.secondary)
        } else if case .measuring = scanner.phase {
            ProgressView().controlSize(.mini)
        }
    }

    @ViewBuilder
    private var removeControl: some View {
        if scanner.working.contains(worktree.id) {
            ProgressView().controlSize(.small)
        } else {
            Button { confirming = true } label: {
                Image(systemName: "trash").font(.system(size: 11))
            }
            .buttonStyle(SubtleIconButtonStyle())
            .help("Remove this worktree")
            .disabled(scanner.isBusy)
        }
    }

    private var confirmation: String {
        var lines = ["Deletes \(worktree.entry.path)"
                     + (worktree.bytes.map { " (\(WorktreeScanner.format($0)))" } ?? "")
                     + ", permanently. Actual disk savings may differ."]
        if let base = worktree.defaultBranch { lines.append("Its commits are already in \(base).") }
        if worktree.inUse {
            lines.append("A terminal or Claude Code session is still working in this folder.")
        }
        lines.append("Bypasses Trash. Recreate the checkout from its branch or merged commit. Git checks local changes again.")
        return lines.joined(separator: "\n\n")
    }

    @ViewBuilder
    private var menu: some View {
        Button("Reveal in Finder") { Task { await Launch.reveal(worktree.entry.path) } }
        Button("Open in Terminal") { Task { await Launch.terminal(at: worktree.entry.path) } }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(worktree.entry.path, forType: .string)
        }
        if WorktreeService.isBulkRemovable(worktree) {
            Divider()
            Button("Remove Worktree…", role: .destructive) { confirming = true }
                .disabled(scanner.isBusy)
        }
    }
}

private struct MergedBranchRow: View {
    let branch: MergedBranch
    @ObservedObject var scanner: WorktreeScanner
    @State private var hovering = false
    @State private var confirming = false

    var body: some View {
        HStack(spacing: Theme.s10) {
            Image(systemName: "arrow.triangle.merge").frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: branch.name).font(Theme.rowTitle).lineLimit(1).truncationMode(.middle)
                Text(verbatim: [branch.repoName, branch.lastCommit?.formatted(WorktreeRow.age)]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.rowSubtitle).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Theme.s8)
            if scanner.working.contains(branch.id) {
                ProgressView().controlSize(.small)
            } else {
                Button { confirming = true } label: {
                    Image(systemName: "trash").font(.system(size: 11))
                }
                .buttonStyle(SubtleIconButtonStyle())
                .help("Delete this branch")
                .disabled(scanner.isBusy)
            }
        }
        .rowInsets()
        .background(hovering ? Theme.rowHover : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .confirmationDialog("Delete branch “\(branch.name)”?", isPresented: $confirming) {
            Button("Delete Branch", role: .destructive) { Task { await scanner.delete(branch) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: "It's merged into \(branch.defaultBranch) in \(branch.repoName). Runs git branch -d, which refuses a branch that isn't merged.")
        }
    }
}
