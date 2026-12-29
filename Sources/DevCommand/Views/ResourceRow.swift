import SwiftUI

struct ResourceRow: View {
    let row: ProjectLoad
    let location: ResourceLocation
    let history: CPUHistory
    let disk: FolderSize?
    let allowed: Bool
    let measuring: String?
    let expanded: Bool
    let toggle: () -> Void
    let measure: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayDensity) private var density
    private var warning: Color { scheme == .dark ? .orange : Color(red: 0.63, green: 0.29, blue: 0.02) }
    @State private var showAll = false
    @State private var selectedGroup: String?

    private var summary: String {
        if row.count == 0 { return "Idle" }
        if let context = location.context { return context }
        let agent = row.agentSummary
        let processes = row.count == 1 ? "1 process" : "\(row.count) processes"
        return [location.branch, agent.isEmpty ? processes : agent].compactMap { $0 }.joined(separator: " · ")
    }

    private var diskValue: String {
        if let bytes = disk?.bytes { return ToolsService.formatBytes(bytes) }
        if !allowed { return "—" }
        if measuring == row.id { return "Sizing…" }
        return disk == nil ? "…" : "Unavailable"
    }

    private var sizeNote: String {
        guard allowed else { return "Outside known projects" }
        if measuring == row.id { return "Measuring folder…" }
        guard let disk else { return "Queued for measurement" }
        guard disk.bytes != nil else { return "Size unavailable" }
        var notes = ["Measured " + disk.date.formatted(date: .omitted, time: .standard)]
        if disk.sharedInstall { notes.append("Shared node_modules excluded") }
        if disk.nestedWorktrees > 0 { notes.append("Includes nested Claude worktrees") }
        return notes.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.caption2.bold())
                            .foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: location.title).font(Theme.rowTitle)
                            Text(verbatim: summary).font(.caption).foregroundStyle(.secondary)
                        }.lineLimit(1).truncationMode(.middle)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(row.count == 0 ? "—" : String(format: "%.1f%%", row.cpu))
                            .foregroundStyle(history.sustained ? warning : .primary)
                        if history.values.count > 1 {
                            trend.frame(width: 52, height: 11).accessibilityHidden(true)
                        }
                    }.frame(width: 60, alignment: .trailing)
                    Text(row.count == 0 ? "—" : ToolsService.formatBytes(row.memory))
                        .frame(width: 86, alignment: .trailing)
                    Text(diskValue).frame(width: 82, alignment: .trailing).help(sizeNote)
                }.font(.callout.monospacedDigit()).lineLimit(1)
                    .padding(.vertical, density == .compact ? 5 : 10).contentShape(Rectangle())
            }.buttonStyle(.plain).help(row.id)
                .accessibilityLabel("\(location.title), \(summary), CPU \(row.cpu, specifier: "%.1f") percent, memory \(ToolsService.formatBytes(row.memory)), disk \(diskValue)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Toggle process details")
            if expanded { details.padding(.bottom, 10) }
        }
    }

    private var trend: some View {
        Canvas { context, size in
            let peak = max(100, history.values.max() ?? 0)
            var path = Path()
            for (index, value) in history.values.enumerated() {
                let x = size.width * CGFloat(index) / CGFloat(max(1, history.values.count - 1))
                let point = CGPoint(x: x, y: 1 + (size.height - 2) * (1 - value / peak))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(history.sustained ? warning : .secondary), lineWidth: 1.5)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(location.branch ?? location.context ?? "Project folder", systemImage: "arrow.triangle.branch")
                    .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                Spacer()
                Button { Task { await Launch.reveal(row.id) } } label: {
                    Label("Finder", systemImage: "folder")
                }.buttonStyle(.link).help("Reveal project folder")
            }
            Text(verbatim: (row.id as NSString).abbreviatingWithTildeInPath)
                .textSelection(.enabled).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if row.count > 0 {
                Divider()
                HStack {
                    Text(row.count == 1 ? "1 process" : "\(row.count) processes").fontWeight(.semibold)
                    Spacer()
                    if history.sustained {
                        Label("Sustained", systemImage: "waveform.path.ecg").foregroundStyle(warning)
                            .help("At least one full CPU core over 16 seconds")
                    }
                    Text(String(format: "%.2f cores", row.cpu / 100)).foregroundStyle(.secondary)
                }
                processList
            }
            Divider()
            HStack {
                Text(sizeNote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if allowed {
                    Button("Refresh size", action: measure).buttonStyle(.link)
                        .disabled(measuring != nil || WorktreeScanner.shared.isBusy)
                }
            }
        }.font(.caption).padding(12)
            .background(Theme.chip.opacity(0.66), in: RoundedRectangle(cornerRadius: 10))
    }

    private var processList: some View {
        let groups = row.processGroups
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(groups.prefix(showAll ? groups.count : 4)), id: \.name) { group in
                Button {
                    selectedGroup = selectedGroup == group.name ? nil : group.name
                } label: {
                    HStack {
                        Image(systemName: selectedGroup == group.name ? "chevron.down" : "chevron.right")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(verbatim: group.name).lineLimit(1).truncationMode(.middle)
                        if group.items.count > 1 { Text("×\(group.items.count)").foregroundStyle(.secondary) }
                        Spacer()
                        processValues(group.cpu, group.memory)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Show process IDs")
                if selectedGroup == group.name {
                    ForEach(group.items) { process in
                        HStack {
                            Text("PID \(String(process.id))")
                            Spacer()
                            processValues(process.cpu, process.memory)
                        }.padding(.leading, 18).foregroundStyle(.secondary)
                    }
                }
            }
            if groups.count > 4 {
                Button(showAll ? "Show less" : "Show all \(groups.count) executables") {
                    showAll.toggle()
                }.buttonStyle(.link)
            }
        }.monospacedDigit()
    }

    private func processValues(_ cpu: Double, _ memory: Int64) -> some View {
        Group {
            Text(String(format: "%.1f%%", cpu)).frame(width: 65, alignment: .trailing)
            Text(ToolsService.formatBytes(memory)).frame(width: 82, alignment: .trailing)
        }
    }
}
