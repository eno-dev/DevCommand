import SwiftUI
import AppKit

enum DeckSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case ports = "Ports"
    case sims = "Sims"
    case projects = "Projects"
    case tools = "Tools"
    case doctor = "Doctor"
    case storage = "Storage"
    case worktrees = "Worktrees"

    var id: String { rawValue }
    /// Panels that start hidden: turned on in Settings by whoever wants them.
    var isOptIn: Bool { self == .worktrees }
    var icon: String {
        switch self {
        case .home: return "square.grid.2x2.fill"
        case .ports: return "bolt.horizontal"
        case .sims: return "iphone"
        case .projects: return "folder"
        case .tools: return "wrench.and.screwdriver"
        case .doctor: return "stethoscope"
        case .storage: return "internaldrive"
        case .worktrees: return "arrow.triangle.branch"
        }
    }
}

struct RootView: View {
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.openSettings) private var openSettings
    // Start on the panel that was open last time.
    @State private var section = Preferences.lastSection.flatMap(DeckSection.init(rawValue:)) ?? .home
    /// The current panel's filter text. Owned here so Esc can clear it before closing the popover.
    @State private var filter = ""
    @State private var palette = false
    @State private var storagePage = "Overview"
    @State private var pendingFilter: String?
    @Environment(\.controlActiveState) private var activeState

    init(initial: DeckSection? = nil) {
        if let initial { _section = State(initialValue: initial) }
    }

    private var sections: [DeckSection] {
        settings.orderedSections().filter { settings.sectionEnabled($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.hairline)
            if palette {
                CommandPalette(sections: sections, go: navigate, preferences: showSettings) { palette = false }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
            Divider().overlay(Theme.hairline)
            NetworkBar().background(.quaternary.opacity(0.25))
        }
        .frame(width: 506, height: 622)
        .background(backgroundWash)
        .tint(Theme.action)
        .background(shortcuts)
        .onAppear(perform: normalizeSection)
        .onChange(of: activeState) { _, state in if state == .inactive { palette = false } }
        .onChange(of: settings.enabledSections) { _, _ in normalizeSection() }
        .onChange(of: section) { _, current in
            Preferences.lastSection = current.rawValue
            filter = pendingFilter ?? ""
            pendingFilter = nil
        }
    }

    private func reviewStorage() {
        if sections.contains(.storage) { navigate(.storage, "Overview") }
        else { showSettings() }
    }

    private func showSettings() {
        MenuBarPopover.close()
        openSettings()
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    private func navigate(_ target: DeckSection, _ value: String) {
        palette = false
        if target == .storage { storagePage = value.isEmpty ? "Overview" : value }
        let next = target == .storage ? "" : value
        if target == section { filter = next }
        else { pendingFilter = next; section = target }
    }

    /// Invisible buttons that exist only to carry the keyboard shortcuts: ⌘1 to ⌘5 pick a panel
    /// (in the order shown), and Esc clears an active filter, then closes the popover.
    private var shortcuts: some View {
        Group {
            ForEach(Array(sections.prefix(9).enumerated()), id: \.element) { index, target in
                Button("") { navigate(target, "") }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Button("") {
                if palette { palette = false } else if filter.isEmpty { MenuBarPopover.close() } else { filter = "" }
            }
            .keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private var backgroundWash: some View {
        Color(nsColor: .windowBackgroundColor)
    }

    @ViewBuilder
    private var content: some View {
        let sections = self.sections
        if sections.isEmpty {
            EmptyStateView(icon: "square.dashed", title: "All panels are hidden") {
                SettingsLink { Text("Open Settings") }.font(.caption)
            }
        } else {
            HStack(spacing: 3) {
                ForEach(Array(sections.enumerated()), id: \.element) { index, item in
                    DeckTab(item: item, selected: item == section, shortcut: index + 1) {
                        navigate(item, "")
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            Divider().overlay(Theme.hairline)

            Group {
                switch (sections.contains(section) ? section : sections[0]) {
                case .home: HomeView { navigate($0, "") }
                case .ports: PortsView(filter: $filter)
                case .sims: SimulatorsView()
                case .projects: ProjectsView(filter: $filter)
                case .tools: ToolsView(filter: $filter, reviewStorage: reviewStorage)
                case .doctor: DoctorView(reviewStorage: reviewStorage)
                case .storage: StorageView(page: $storagePage)
                case .worktrees: WorktreesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var headerBar: some View {
        HStack(spacing: Theme.s10) {
            Image(nsImage: Brand.logo).resizable().interpolation(.high)
                .frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("DevCommand").font(.system(size: 15, weight: .semibold))
            }
            Spacer()
            Button { palette.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    Text("⌘K").font(.caption.weight(.medium))
                }.padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Theme.chip, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).keyboardShortcut("k").help("Find commands and projects")
            if sections.contains(.storage) {
                DiskShortcut { navigate(.storage, "") }
            }
            Button(action: showSettings) {
                Image(systemName: "gearshape").font(.system(size: 14))
            }
            .buttonStyle(SubtleIconButtonStyle())
            .keyboardShortcut(",").help("Settings — panels, tools, launch at login")

            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power").font(.system(size: 14))
            }
            .buttonStyle(SubtleIconButtonStyle())
            .help("Quit DevCommand")
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, Theme.s10)
    }

    private func normalizeSection() {
        if !sections.contains(section) { section = sections.first ?? .home }
    }
}

private struct DeckTab: View {
    let item: DeckSection
    let selected: Bool
    let shortcut: Int
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: item.icon).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(item.rawValue).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.88)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .foregroundStyle(selected ? Theme.accent : hover ? Color.primary : Color.secondary)
            .background(selected ? Theme.accent.opacity(0.13) : hover ? Theme.rowHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(item.rawValue)  ⌘\(shortcut)")
    }
}
