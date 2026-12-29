import SwiftUI

struct StorageSummary: View {
    let rows: [WorktreeStatus]
    let caches: [ToolsService.CacheUsage]
    let growth: Int64?
    let skipped: Int
    let duplicates: Int
    private let size = ToolsService.formatBytes

    var body: some View {
        let totals = ReviewTotals(rows, caches: caches)
        let incomplete = skipped + totals.incomplete
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                metric("To Trash", totals.installs + totals.caches, "arrow.uturn.backward")
                Divider().frame(height: 30)
                metric("Git removal", totals.checkouts, "minus.circle")
                Divider().frame(height: 30)
                metric("Protected", totals.protected, "lock")
            }
            if incomplete > 0 {
                Label("Partial scan · \(incomplete) unavailable or changed. Excluded from totals.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if duplicates > 0 {
                Text("Counted \(duplicates) overlapping paths once. Parent folders are protected.").font(.caption)
            }
            if let growth {
                Text("Worktree change in the last day   " + (growth < 0 ? "−" : "+") + size(abs(growth)))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }.padding(12).background(Theme.chip.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private func metric(_ name: String, _ bytes: Int64, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: icon).foregroundStyle(.secondary).font(.caption).lineLimit(1)
            Text(size(bytes)).monospacedDigit().font(.system(size: 16, weight: .semibold, design: .rounded))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StorageReview: View {
    let installs: [WorktreeStatus]
    let caches: [ToolsService.CacheUsage]
    let busy: Bool
    let cancel: () -> Void
    let approve: () -> Void
    private let size = ToolsService.formatBytes

    var body: some View {
        let bytes = installs.reduce(Int64(0)) { $0 + $1.dependencies.bytes } + caches.reduce(Int64(0)) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Review before moving to Trash").font(.title3.weight(.semibold))
                Spacer()
                Text(size(bytes)).monospacedDigit().font(.headline)
            }
            Text("DevCommand will recheck each folder. Changed or busy folders stay in place.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(installs) { row in
                        item(row.displayLocation, row.id + "/node_modules", row.dependencies.bytes,
                             "Idle local install with matching npm lock metadata.")
                    }
                    ForEach(caches, id: \.path) { cache in
                        item(cache.name, cache.path, cache.bytes, cache.isBuild ?
                             "Generated build files. The next build may take longer." :
                             "Rebuildable cache. Downloads may be needed again.")
                    }
                }.padding(.vertical, 3)
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Source, branches and Xcode logs stay in place", systemImage: "lock").font(.callout.weight(.medium))
                Text("Use Put Back in Finder’s Trash to restore a folder. Space returns only after you empty Trash. Shared APFS blocks can reduce savings.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            }.padding(12).background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Move to Trash", role: .destructive, action: approve)
                    .disabled(busy || bytes == 0)
            }
        }.padding(20).frame(width: 458, height: 410)
    }

    private func item(_ name: String, _ path: String, _ bytes: Int64, _ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: name).font(Theme.rowTitle).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(size(bytes)).monospacedDigit()
            }
            Text(verbatim: path).font(Theme.mono(11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(reason).font(.caption).foregroundStyle(.secondary)
        }
    }
}
