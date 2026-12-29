import SwiftUI

struct PanelPreferences: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        let items = settings.orderedSections()
        let visible = settings.visibleSections
        let restore: (() -> Void)? = items == DeckSection.allCases ? nil : { settings.restorePanelOrder() }
        VStack(alignment: .leading, spacing: Theme.s16) {
            SettingsHeading(page: .panels,
                            caption: visible.isEmpty ? "Turn on a panel to show it in DevCommand."
                                : "Drag to reorder. Keyboard shortcuts follow the visible order.",
                            count: "\(visible.count) of \(items.count) visible",
                            restoreOrder: restore)
            VisibilityList(items: items, move: settings.moveSections) { section in
                VisibilityRow(icon: section.icon, title: section.rawValue, detail: detail(section),
                              shortcut: section.shortcut(in: visible),
                              enabled: Binding(get: { settings.sectionEnabled(section) },
                                               set: { settings.toggleSection(section, $0) }))
            }
        }
    }

    private func detail(_ section: DeckSection) -> String {
        switch section {
        case .home: return "Project activity, CPU, memory and disk usage"
        case .ports: return "Local servers and listening ports"
        case .sims: return "Simulators and connected devices"
        case .projects: return "Favorite projects and run commands"
        case .tools: return "Generators, converters and maintenance actions"
        case .doctor: return "Development environment checks"
        case .storage: return "Disk usage, cleanup reviews and storage rules"
        case .worktrees:
            return settings.sectionEnabled(.storage)
                ? "Show Storage’s Git tab as a separate panel"
                : "Git worktrees, branches and merge status"
        }
    }
}

struct ToolPreferences: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        let items = settings.orderedTools()
        let count = items.filter { settings.toolEnabled($0) }.count
        let restore: (() -> Void)? = items == DevTool.allCases ? nil : { settings.restoreToolOrder() }
        VStack(alignment: .leading, spacing: Theme.s16) {
            SettingsHeading(page: .tools, caption: "Drag to reorder the actions in the Tools panel.",
                            count: "\(count) of \(items.count) enabled",
                            restoreOrder: restore)
            if !settings.sectionEnabled(.tools) {
                HStack {
                    Label("The Tools panel is hidden.", systemImage: "eye.slash")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show panel") { settings.toggleSection(.tools, true) }.controlSize(.small)
                }
            }
            VisibilityList(items: items, move: settings.moveTools) { tool in
                VisibilityRow(icon: tool.icon, title: tool.title, detail: tool.subtitle,
                              enabled: Binding(get: { settings.toolEnabled(tool) },
                                               set: { settings.toggleTool(tool, $0) }))
            }
        }
    }
}

/// Keep hidden items in the same list so drag offsets always refer to the full saved order.
private struct VisibilityList<Item: Identifiable, Row: View>: View where Item.ID == String {
    let items: [Item]
    let move: (IndexSet, Int) -> Void
    @ViewBuilder let row: (Item) -> Row
    @Environment(\.displayDensity) private var density

    var body: some View {
        List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item)
                    .settingsAnchor(item.id)
                    .overlay(alignment: .bottom) {
                        if index < items.count - 1 {
                            Divider().padding(.leading, 68)
                        }
                    }
                    .contextMenu {
                        Button("Move Up") { move(IndexSet(integer: index), index - 1) }
                            .disabled(index == 0)
                        Button("Move Down") { move(IndexSet(integer: index), index + 2) }
                            .disabled(index == items.count - 1)
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
            .onMove(perform: move)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, density.settingsRowHeight)
        .settingsSurface()
    }
}

private struct VisibilityRow: View {
    let icon: String
    let title: String
    let detail: String
    var shortcut: Int? = nil
    @Binding var enabled: Bool
    @Environment(\.displayDensity) private var density

    var body: some View {
        HStack(spacing: Theme.s12) {
            Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary).frame(width: 12).accessibilityHidden(true)
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .foregroundStyle(enabled ? Theme.accent : Color.secondary)
                .frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.s2) {
                Text(title).font(.body.weight(.medium))
                    .foregroundStyle(enabled ? Color.primary : .secondary)
                Text(detail).font(Theme.rowSubtitle).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.s4)
            if let shortcut { SettingsKey(keys: "⌘\(shortcut)") }
            SettingsSwitch(title: title, isOn: $enabled, showsTitle: false)
                .controlSize(.small).fixedSize()
        }
        .padding(.horizontal, Theme.s14).padding(.vertical, density == .compact ? Theme.s4 : Theme.s8)
        .frame(minHeight: density.settingsRowHeight)
        .contentShape(Rectangle())
    }
}
