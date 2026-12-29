import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @State private var tab = "Panels"
    private let choices = [("Panels","square.grid.2x2"), ("Tools","wrench.and.screwdriver"), ("General","gearshape")]
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(nsImage: Brand.logo).resizable().interpolation(.high)
                        .frame(width: 26, height: 26).accessibilityHidden(true)
                    Text("DevCommand").font(.headline)
                }.padding(.bottom, 14)
                ForEach(choices, id: \.0) { choice in
                    Button { tab = choice.0 } label: {
                        Label(choice.0, systemImage: choice.1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9).background(tab == choice.0 ? Theme.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text("⌘K  Command palette").font(.caption).foregroundStyle(.secondary)
            }.padding(14).frame(width: 166).background(.thinMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(tab).font(.title2.weight(.semibold)).padding(18)
                Divider()
                switch tab {
                case "Panels": PanelsSettings()
                case "Tools": ToolsSettings()
                default: GeneralSettings()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(width: 635, height: 510).tint(Theme.action)
    }
}

private struct PanelsSettings: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        List {
            Section {
                ForEach(settings.orderedSections()) { section in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Label(section.rawValue, systemImage: section.icon)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { settings.sectionEnabled(section) },
                            set: { settings.toggleSection(section, $0) }
                        )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
                .onMove { settings.moveSections(from: $0, to: $1) }
            } header: {
                Text("Drag to reorder · toggle to show or hide")
            }
        }
    }
}

private struct ToolsSettings: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        List {
            Section {
                ForEach(settings.orderedTools()) { tool in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(tool.title)
                                Text(tool.subtitle).font(.caption2).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: tool.icon)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { settings.toolEnabled(tool) },
                            set: { settings.toggleTool(tool, $0) }
                        )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
                .onMove { settings.moveTools(from: $0, to: $1) }
            } header: {
                Text("Drag to reorder · toggle to show or hide")
            }
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var confirmingUninstall = false
    @State private var update: UpdateState = .idle

    private enum UpdateState: Equatable {
        case idle, checking
        case done(UpdateService.Outcome)
    }

    /// Read from the bundle's Info.plist so it can't drift from the actual build.
    /// Falls back to "dev" when run via `swift run` (no bundle).
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        default: return "dev"
        }
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        LoginItem.setEnabled(newValue)
                        launchAtLogin = LoginItem.isEnabled
                    }
            }
            Section("Global shortcut") {
                LabeledContent("Open DevCommand") { ShortcutRecorder() }
                if settings.hotKeyRejected {
                    Text("macOS wouldn't register that shortcut. Another app may own it, so try a different one.")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Opens (or closes) DevCommand from any app. Click, then press the keys you want; "
                       + "include ⌃ or ⌥ so it can't collide with an everyday shortcut.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Privacy") {
                Toggle("Show public IP", isOn: $settings.showPublicIP)
                Text("Off by default: DevCommand makes no outbound request until you ask. Leave it off "
                   + "and reveal your IP on demand by clicking the Public chip, or turn it on to always show it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Dev folders") {
                ForEach(settings.devRoots, id: \.self) { root in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text((root as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.head)
                        Spacer()
                        Button {
                            settings.removeRoot(root)
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this folder")
                        .disabled(settings.devRoots.count == 1)
                    }
                }
                Button {
                    pickFolders()
                } label: {
                    Label("Add folder…", systemImage: "folder.badge.plus")
                }
            }
            Section("Apps") {
                LabeledContent("Editor") { EditorPicker() }
                LabeledContent("Terminal") { TerminalPicker() }
            }
            Section("About") {
                LabeledContent("Version", value: Self.appVersion)
                if Bundle.main.bundleIdentifier != "com.eno.devcommand.preview" {
                HStack(spacing: Theme.s8) {
                    Button("Check for Updates…") { checkForUpdates() }
                        .disabled(update == .checking)
                    Spacer()
                    updateStatus
                }
                Button("Uninstall DevCommand…", role: .destructive) { confirmingUninstall = true }
                }
                Text("Press ⌘K in the menu to find commands and projects.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
        .confirmationDialog("Uninstall DevCommand?", isPresented: $confirmingUninstall) {
            Button("Move to Trash & Quit", role: .destructive) { uninstall() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes DevCommand.app, its preferences, and the launch-at-login item.")
        }
    }

    /// What the last update check found, with the one action that follows from it.
    @ViewBuilder
    private var updateStatus: some View {
        switch update {
        case .idle:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
        case .done(.upToDate):
            Label("You're up to date", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
            if sourceRepo != nil {
                Button("Pull & Rebuild") { installUpdate() }.controlSize(.small)
                    .help("Pull the newest source, which can be ahead of the last release, and reinstall")
            }
        case .done(.available(let version)):
            Text(verbatim: "Version \(version) is available").font(.caption)
            Button(sourceRepo != nil ? "Update Now" : "Download") { installUpdate() }.controlSize(.small)
        case .done(.failed):
            Text("Couldn't reach GitHub").font(.caption).foregroundStyle(.secondary)
            Button("Open Releases Page") { NSWorkspace.shared.open(UpdateService.releasesPage) }
                .controlSize(.small)
        }
    }

    /// The source checkout this build was installed from, when it still exists (see `install.sh`).
    private var sourceRepo: String? {
        guard let repo = Preferences.sourceRepo,
              FileManager.default.fileExists(atPath: (repo as NSString).appendingPathComponent(".git"))
        else { return nil }
        return repo
    }

    /// Ask GitHub for the latest release: one request, made only because the button was clicked.
    private func checkForUpdates() {
        update = .checking
        Task { update = .done(await UpdateService.check()) }
    }

    /// From a source checkout: pull + reinstall in Terminal (it relaunches the new build).
    /// Otherwise open the release page, where the new dmg is.
    private func installUpdate() {
        if let repo = sourceRepo {
            Task { await Launch.inTerminal("git pull --ff-only && zsh scripts/install.sh",
                                           cwd: repo, title: "DevCommand update") }
        } else {
            NSWorkspace.shared.open(UpdateService.releasesPage)
        }
    }

    /// One-click clean removal: drop the login item, wipe prefs, move the app to the Trash, quit.
    private func uninstall() {
        LoginItem.setEnabled(false)
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)
        NSApp.terminate(nil)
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
    @ObservedObject private var settings = SettingsStore.shared
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: Theme.s6) {
            Button(recording ? "Press shortcut…" : (settings.hotKey?.display ?? "Record Shortcut")) {
                if recording { stop() } else { start() }
            }
            if settings.hotKey != nil, !recording {
                Button { settings.hotKey = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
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

/// A dropdown of installed editors, each shown with its real app icon.
private struct EditorPicker: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var apps: [EditorApp] = []

    var body: some View {
        Menu {
            ForEach(apps) { app in
                Button {
                    settings.editorApp = app.name
                } label: {
                    Image(nsImage: EditorApps.icon(forName: app.name))
                    Text(app.name)
                }
            }
            Divider()
            Button("Choose…") { choose() }
        } label: {
            HStack(spacing: 6) {
                Image(nsImage: EditorApps.icon(forName: settings.editorApp))
                Text(settings.editorApp.isEmpty ? "Choose…" : settings.editorApp)
            }
        }
        .fixedSize()
        .onAppear(perform: reload)
    }

    private func reload() {
        var found = EditorApps.installed()
        if !settings.editorApp.isEmpty, !found.contains(where: { $0.name == settings.editorApp }) {
            let path = EditorApps.path(forName: settings.editorApp) ?? settings.editorApp
            found.insert(EditorApp(id: path, name: settings.editorApp), at: 0)
        }
        apps = found
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use Editor"
        if panel.runModal() == .OK, let url = panel.url {
            settings.editorApp = url.deletingPathExtension().lastPathComponent
            reload()
        }
    }
}

/// A dropdown of installed terminals, each shown with its real app icon. Defaults to Terminal.
private struct TerminalPicker: View {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var apps: [TerminalApp] = []

    var body: some View {
        Menu {
            ForEach(apps) { app in
                Button {
                    settings.terminalApp = app.name
                } label: {
                    Image(nsImage: TerminalApps.icon(forName: app.name))
                    Text(app.name)
                }
            }
            Divider()
            Button("Choose…") { choose() }
        } label: {
            HStack(spacing: 6) {
                Image(nsImage: TerminalApps.icon(forName: settings.terminalApp))
                Text(settings.terminalApp.isEmpty ? "Terminal" : settings.terminalApp)
            }
        }
        .fixedSize()
        .onAppear(perform: reload)
    }

    private func reload() {
        var found = TerminalApps.installed()
        if !settings.terminalApp.isEmpty, !found.contains(where: { $0.name == settings.terminalApp }) {
            let path = TerminalApps.path(forName: settings.terminalApp) ?? settings.terminalApp
            found.insert(TerminalApp(id: path, name: settings.terminalApp), at: 0)
        }
        apps = found
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use Terminal"
        if panel.runModal() == .OK, let url = panel.url {
            settings.terminalApp = url.deletingPathExtension().lastPathComponent
            reload()
        }
    }
}
