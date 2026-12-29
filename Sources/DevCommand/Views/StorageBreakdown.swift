import SwiftUI

struct StorageBreakdown: View {
    let rows: [WorktreeStatus]
    let caches: [ToolsService.CacheUsage]
    let review: (CleanupHint) -> Void
    @State private var detail: Int?
    @State private var more = false
    @State private var expand = false
    private let names = ["Root installs", "Other worktree files", "Other locations"]
    private let colors = [Color.teal, Color.indigo, Theme.accent]
    private var parts: [Int64] { CommandCenter.breakdown(rows, caches: caches) }
    private var total: Int64 { parts.reduce(0,+) }

    var body: some View {
        let hints = CommandCenter.hints(rows, caches: caches)
        HStack(spacing: 22) {
            ZStack {
                Circle().stroke(Theme.chip, lineWidth: 12)
                ForEach(names.indices, id: \.self) { index in
                    let start = Double(parts.prefix(index).reduce(0,+)) / Double(max(1,total))
                    let span = Double(parts[index]) / Double(max(1,total))
                    if span > 0 {
                        Circle().trim(from: start, to: min(1,start + span - min(span * 0.1,0.008)))
                            .stroke(colors[index].opacity(detail == nil || detail == index ? 1 : 0.24), lineWidth: 12)
                            .rotationEffect(.degrees(-90))
                    }
                }
                VStack(spacing: 1) {
                    Text(ToolsService.formatBytes(detail.map { parts[$0] } ?? total))
                        .font(.system(size: 16, weight: .semibold, design: .rounded)).minimumScaleFactor(0.75).lineLimit(1)
                    Text(detail == nil ? "measured" : "selected").foregroundStyle(.secondary).font(.caption)
                }.padding(10)
            }.frame(width: 100, height: 100).accessibilityHidden(true)
            VStack(spacing: 4) {
                ForEach(names.indices, id: \.self) { index in
                    Button {
                        detail = detail == index ? nil : index
                        expand = false
                    } label: {
                        HStack {
                            Circle().fill(colors[index]).frame(width: 8, height: 8)
                            Text(names[index]).font(.callout)
                            Spacer()
                            Text(ToolsService.formatBytes(parts[index])).font(.callout.weight(.medium)).monospacedDigit()
                            Image(systemName: detail == index ? "chevron.down" : "chevron.right")
                                .font(.caption2).foregroundStyle(.secondary).frame(width: 10)
                        }.padding(7).background(detail == index ? Theme.chip : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.leading, 9).padding(.vertical, 7)
        if let detail {
            let entries = folders(detail)
            if entries.isEmpty { Text("No folders measured here.").foregroundStyle(.secondary) }
            ForEach(entries.prefix(expand ? entries.count : 5), id: \.path) { entry in
                Button { Task { await Launch.reveal(entry.path) } } label: {
                    HStack {
                        Image(systemName: "folder").foregroundStyle(colors[detail])
                        Text(verbatim: entry.title).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(ToolsService.formatBytes(entry.bytes)).monospacedDigit()
                    }.font(.callout).contentShape(Rectangle())
                }.buttonStyle(.plain).help(entry.path)
            }
            if entries.count > 5 {
                Button(expand ? "Show fewer" : "All \(entries.count) folders") { expand.toggle() }.buttonStyle(.link)
            }
        }
        CheckoutDetails(rows: rows)
        if !hints.isEmpty {
            Divider()
            HStack {
                Text("Cleanup review").font(.headline)
                Spacer()
                Text("Lower risk first").foregroundStyle(.secondary).font(.caption)
            }
            ForEach(hints.prefix(more ? hints.count : 3)) { hint in
                Button { review(hint) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: hint.kind != .checkout ? "arrow.uturn.backward" : "exclamationmark.triangle")
                            .foregroundStyle(hint.kind != .checkout ? Color.teal : Theme.accent).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: hint.title).font(Theme.rowTitle).lineLimit(1).truncationMode(.middle)
                            Text(hint.explanation).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(ToolsService.formatBytes(hint.bytes)).monospacedDigit()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(hint.id)
            }
            if hints.count > 3 {
                Button(more ? "Show fewer" : "Review all \(hints.count) suggestions") { more.toggle() }.buttonStyle(.link)
            }
        }
    }

    private struct Folder {
        let path: String
        let title: String
        let bytes: Int64
    }

    private func folders(_ index: Int) -> [Folder] {
        if index == 2 { return caches.map { Folder(path: $0.path, title: $0.name, bytes: $0.bytes) } }
        return rows.compactMap { row -> Folder? in
            guard row.bytes != nil, !row.measurementFailed else { return nil }
            let bytes = index == 0 ? row.dependencies.bytes : (row.bytes ?? 0) - row.dependencies.bytes
            guard bytes > 0 else { return nil }
            return Folder(path: index == 0 ? row.id + "/node_modules" : row.id,
                          title: row.displayLocation, bytes: bytes)
        }.sorted { $0.bytes > $1.bytes }
    }
}

private extension CleanupHint {
    var explanation: String {
        switch kind {
        case .install: return "Move dependencies to Trash · keep source"
        case .download: return "Move to Trash · may need to download again"
        case .build: return "Move to Trash · rebuild on demand"
        case .checkout: return "Permanent · review merged checkout"
        }
    }
}

extension TreeFootprint {
    var details: String {
        [("Nested npm", nested), ("Pods", pods), ("Builds", builds)]
            .filter { $0.1 > 0 }
            .map { $0.0 + " " + ToolsService.formatBytes($0.1) }
            .joined(separator: " · ")
    }
}

private struct CheckoutDetails: View {
    let rows: [WorktreeStatus]

    var body: some View {
        let measured = rows.filter { $0.bytes != nil && !$0.measurementFailed }
        let summary = measured.compactMap(\.footprint).reduce(into: TreeFootprint(total: 0)) { sum, item in
            sum.nested += item.nested
            sum.pods += item.pods
            sum.builds += item.builds
        }
        let repeated = CommandCenter.repeatedInstalls(measured)
        if !measured.isEmpty {
            DisclosureGroup("Worktrees by agent and project") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(["Claude", "Codex", "Git"], id: \.self) { name in
                        let matches = measured.filter { $0.agent == name }
                        if !matches.isEmpty {
                            HStack {
                                Text("\(name) · \(matches.count)")
                                Spacer()
                                Text(ToolsService.formatBytes(matches.reduce(0) { $0 + ($1.bytes ?? 0) })).monospacedDigit()
                            }
                        }
                    }
                    if !summary.details.isEmpty {
                        Text("Included in worktree sizes").font(.caption.weight(.semibold))
                        Text(summary.details).font(.caption).foregroundStyle(.secondary)
                    }
                    if !repeated.isEmpty {
                        Divider()
                        Text("Matching npm installs").font(.callout.weight(.medium))
                        ForEach(repeated, id: \.repo) { group in
                            HStack {
                                Text(verbatim: (group.repo as NSString).lastPathComponent + " × \(group.count)").lineLimit(1)
                                Spacer()
                                Text(ToolsService.formatBytes(group.bytes)).monospacedDigit()
                            }.help(group.repo)
                        }
                        Text("Matching package and lock metadata. Copies may share blocks. See Rules for reuse on new worktrees.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.top, 6).font(.callout)
            }
        }
    }
}
