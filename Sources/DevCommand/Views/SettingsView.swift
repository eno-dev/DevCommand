import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
    case panels = "Panels", tools = "Tools", menuBar = "Menu bar", general = "General", workspace = "Workspace", about = "About"

    var id: Self { self }

    var icon: String {
        switch self {
        case .panels: return "square.grid.2x2"
        case .tools: return "wrench.and.screwdriver"
        case .menuBar: return "menubar.rectangle"
        case .general: return "gearshape"
        case .workspace: return "folder"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 728, height: 544)
    @ObservedObject private var settings: SettingsStore
    @State private var page: SettingsPage
    @State private var query: String
    @State private var target: String?
    @FocusState private var searching: Bool

    init(initial: SettingsPage = .panels, settings: SettingsStore? = nil, query: String = "") {
        self.settings = settings ?? .shared
        _page = State(initialValue: initial)
        _query = State(initialValue: query)
    }

    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func navigate(to page: SettingsPage, key: String? = nil) {
        self.page = page
        searching = false
        target = key
        query = ""
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.s4) {
                HStack(spacing: Theme.s8) {
                    Image(nsImage: Brand.logo).resizable().interpolation(.high)
                        .frame(width: 32, height: 32).accessibilityHidden(true)
                    Text("DevCommand").font(.system(size: 15, weight: .semibold))
                }
                .padding(.leading, Theme.s6).padding(.bottom, Theme.s12)
                searchField.padding(.bottom, Theme.s10)
                ForEach(SettingsPage.allCases) { target in
                    if target == .menuBar {
                        Divider().padding(.horizontal, Theme.s8).padding(.vertical, Theme.s10)
                    }
                    if target == .about { Spacer() }
                    SettingsLinkRow(page: target, selected: !hasQuery && page == target) {
                        navigate(to: target)
                    }
                }
            }
            .padding(.horizontal, Theme.s12).padding(.vertical, Theme.s20)
            .frame(width: 184)
            .background(.thinMaterial)
            Divider()
            Group {
                if hasQuery {
                    SettingsResults(results: SettingsSearch.results(query)) { navigate(to: $0.page, key: $0.key) }
                } else {
                    ScrollViewReader { reader in
                        detail.environment(\.settingsTarget, target)
                            .task(id: target) {
                                guard let target else { return }
                                await Task.yield()
                                guard !Task.isCancelled else { return }
                                reader.scrollTo(target, anchor: .center)
                                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                                self.target = nil
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Theme.s20)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(Theme.action)
        .environment(\.displayDensity, settings.density)
        .background {
            Button("Find in Settings") { searching = true }
                .keyboardShortcut("f").opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    private var searchField: some View {
        HStack(spacing: Theme.s6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $query).textFieldStyle(.plain).focused($searching)
                .accessibilityLabel("Search settings")
                .onSubmit {
                    if let item = SettingsSearch.results(query).first { navigate(to: item.page, key: item.key) }
                }
                .onExitCommand { query = ""; searching = false }
            if query.isEmpty {
                Text("⌘F").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            } else {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.s8).frame(height: 29)
        .background(Theme.chip, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Theme.action : Theme.hairline))
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .panels: PanelPreferences(settings: settings)
        case .tools: ToolPreferences(settings: settings)
        case .menuBar: MenuBarSettings(settings: settings)
        case .general: GeneralSettings(settings: settings)
        case .workspace: WorkspaceSettings(settings: settings)
        case .about: AboutSettings()
        }
    }
}

private struct SettingsLinkRow: View {
    let page: SettingsPage
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.s10) {
                Image(systemName: page.icon).font(.system(size: 14, weight: .medium))
                    .frame(width: 18).accessibilityHidden(true)
                Text(page.rawValue).font(.body.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Theme.accent : hovered ? Color.primary : Color.secondary)
            .padding(.horizontal, Theme.s12).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(selected ? Theme.accent.opacity(0.13) : hovered ? Theme.rowHover : .clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct GeneralSettings: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.s16) {
                SettingsHeading(page: .general)
                SettingsGroup {
                    LabeledContent("Appearance") {
                        Picker("Appearance", selection: $settings.appearance) {
                            ForEach(AppAppearance.allCases, id: \.self) { choice in
                                Text(choice.rawValue.capitalized).tag(choice)
                            }
                        }
                        .labelsHidden().pickerStyle(.segmented).fixedSize().frame(minWidth: 204, alignment: .trailing)
                    }
                    .settingsAnchor("appearance")
                    Divider()
                    StartupToggle().settingsAnchor("launch")
                }
                SettingsGroup(title: "Keyboard shortcuts") {
                    LabeledContent("Open DevCommand from any app") { ShortcutRecorder(settings: settings) }
                    if settings.hotKeyRejected {
                        Text("macOS couldn’t register this shortcut. Try another combination.")
                            .font(Theme.rowSubtitle).foregroundStyle(.orange)
                    } else {
                        Text("Include Control (⌃) or Option (⌥). Press Esc to cancel recording.")
                            .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                    }
                    Divider()
                    LabeledContent("Command palette in the menu") { SettingsKey(keys: "⌘K") }
                    LabeledContent("Settings in the menu") { SettingsKey(keys: "⌘,") }
                }
                .settingsAnchor("shortcut")
                SettingsGroup(title: "Privacy") {
                    SettingsSwitch(title: "Show public IP automatically", isOn: $settings.showPublicIP)
                    Text("Uses OpenDNS, then ipify if needed. When off, click Show in the menu to look up your IP.")
                        .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .settingsAnchor("privacy")
            }
        }
    }
}

private struct WorkspaceSettings: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.s16) {
                SettingsHeading(page: .workspace)
                SettingsGroup(title: "Default apps") {
                    DefaultAppPicker(title: "Editor", symbol: "chevron.left.forwardslash.chevron.right",
                                     fallback: "Choose…", selection: $settings.editorApp) {
                        EditorApps.installed().map(\.name)
                    }
                    .settingsAnchor("editor")
                    Divider()
                    DefaultAppPicker(title: "Terminal", symbol: "terminal",
                                     fallback: "Terminal", selection: $settings.terminalApp) {
                        TerminalApps.installed().map(\.name)
                    }
                    .settingsAnchor("terminal")
                }
                SettingsGroup(title: "Development folders") {
                    Text("DevCommand looks for projects in these folders. Removing a folder from this list leaves its files on disk.")
                        .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(settings.devRoots, id: \.self) { root in
                        Divider()
                        HStack(spacing: Theme.s10) {
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(verbatim: (root as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).help(root)
                            Spacer()
                            Button { settings.removeRoot(root) } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(SubtleIconButtonStyle())
                            .accessibilityLabel("Remove \(root) from DevCommand")
                            .help(settings.devRoots.count == 1 ? "Keep at least one folder" : "Remove from DevCommand")
                            .disabled(settings.devRoots.count == 1)
                            .opacity(settings.devRoots.count == 1 ? 0.45 : 1)
                        }
                    }
                    Divider()
                    Button(action: pickFolders) {
                        Label("Add Folder…", systemImage: "folder.badge.plus")
                    }
                }
                .settingsAnchor("folders")
                SettingsGroup(title: "Transfer preferences") {
                    SettingsTransferView(settings: settings)
                }
                .settingsAnchor("transfer")
            }
        }
    }

    private func pickFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: settings.devRoots.first ?? NSHomeDirectory())
        panel.prompt = "Add Folder"
        if panel.runModal() == .OK {
            for url in panel.urls { settings.addRoot(url.path) }
        }
    }
}

/// Sets the global shortcut: click, then press the combination. One key press always ends the
/// recording (Esc, or a combination without ⌃ or ⌥, just cancels), and ✕ removes the shortcut.
private struct ShortcutRecorder: View {
    @ObservedObject var settings: SettingsStore
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: Theme.s6) {
            Button(recording ? "Press shortcut…" : (settings.hotKey?.display ?? "Record Shortcut")) {
                if recording { stop() } else { start() }
            }
            .accessibilityLabel(recording ? "Cancel recording" : "Record global shortcut")
            .accessibilityValue(settings.hotKey?.display ?? "Not assigned")
            if settings.hotKey != nil, !recording {
                Button { settings.hotKey = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove the shortcut")
                .help("Remove the shortcut")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // The first key press ends the recording whatever it is, so the monitor can never
            // outlive it and keep swallowing keys.
            if let hotKey = HotKey(keyCode: event.keyCode, flags: event.modifierFlags,
                                   characters: event.charactersIgnoringModifiers) {
                settings.hotKey = hotKey
            }
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

/// Use the installed app name for launching and keep custom choices in the menu.
private struct DefaultAppPicker: View {
    let title: String
    let symbol: String
    let fallback: String
    @Binding var selection: String
    let installed: () -> [String]
    @State private var names: [String] = []

    var body: some View {
        HStack(spacing: Theme.s10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            Text(title)
            Spacer()
            Menu {
                ForEach(names, id: \.self) { name in
                    Button { selection = name } label: {
                        Image(nsImage: InstalledApps.icon(forName: name))
                        Text(verbatim: name)
                    }
                }
                Divider()
                Button("Choose…", action: choose)
            } label: {
                Text(verbatim: selection.isEmpty ? fallback : selection)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: 240, alignment: .trailing)
            .accessibilityLabel(title)
            .accessibilityValue(selection.isEmpty ? fallback : selection)
            .help(selection.isEmpty ? fallback : selection)
            .onAppear(perform: reload)
        }
    }

    private func reload() {
        var found = installed()
        if !selection.isEmpty, !found.contains(selection) { found.insert(selection, at: 0) }
        names = found
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use \(title)"
        if panel.runModal() == .OK, let url = panel.url {
            selection = url.deletingPathExtension().lastPathComponent
            reload()
        }
    }
}
