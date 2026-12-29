import SwiftUI

struct SettingsBuild {
    static let current = SettingsBuild(bundleID: Bundle.main.bundleIdentifier, url: Bundle.main.bundleURL)

    let bundleID: String?
    let url: URL

    var isPreview: Bool {
        bundleID == "com.eno.devcommand.preview" || bundleID?.hasPrefix("com.eno.devcommand.preview.") == true
    }

    var canUninstall: Bool {
        bundleID == "com.eno.devcommand" && url.pathExtension == "app"
    }

    /// Keep the app running with its preferences intact if Finder cannot move the bundle.
    func uninstall(moveToTrash: (URL) throws -> Void, finish: (String) -> Void) throws {
        guard canUninstall, let bundleID else { return }
        try moveToTrash(url)
        finish(bundleID)
    }

    /// Read from the bundle's Info.plist so it can't drift from the actual build.
    /// Falls back to "dev" when run via `swift run` (no bundle).
    static var appVersion: String {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return "dev" }
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        default: return "dev"
        }
    }
}

struct AboutSettings: View {
    @State private var confirmingUninstall = false
    @State private var uninstallFailed = false
    @State private var update: UpdateState = .idle

    private enum UpdateState: Equatable {
        case idle, checking
        case done(UpdateService.Outcome)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.s20) {
                SettingsHeading(page: .about)
                HStack(spacing: Theme.s14) {
                    Image(nsImage: Brand.logo).resizable().interpolation(.high)
                        .frame(width: 62, height: 62).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.s4) {
                        Text("DevCommand").font(.title2.weight(.semibold))
                        Text(SettingsBuild.appVersion == "dev" ? "Development build" : "Version \(SettingsBuild.appVersion)")
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .settingsAnchor("version")
                if !SettingsBuild.current.isPreview {
                    SettingsGroup(title: "Updates") {
                        HStack(spacing: Theme.s8) {
                            Text("Check GitHub for a new release.").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("Check for Updates…", action: checkForUpdates)
                                .disabled(update == .checking)
                        }
                        if update != .idle {
                            HStack(spacing: Theme.s8) { updateStatus }
                        }
                    }
                    .settingsAnchor("updates")
                }
                SettingsGroup(title: "Help") {
                    Link(destination: URL(string: "https://github.com/eno-dev/DevCommand#using-it")!) {
                        Label("User guide", systemImage: "book")
                    }
                    Divider()
                    Link(destination: URL(string: "https://github.com/eno-dev/DevCommand/issues")!) {
                        Label("Issues on GitHub", systemImage: "arrow.up.right.square")
                    }
                }
                .settingsAnchor("help")
                if SettingsBuild.current.canUninstall {
                    SettingsGroup(title: "Uninstall") {
                        Text("Moves the app to Trash and removes its preferences and login item.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Uninstall DevCommand…", role: .destructive) { confirmingUninstall = true }
                    }
                    .settingsAnchor("uninstall")
                }
            }
        }
        .confirmationDialog("Uninstall DevCommand?", isPresented: $confirmingUninstall) {
            Button("Move to Trash & Quit", role: .destructive) { uninstall() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes DevCommand.app, its preferences, and the launch-at-login item.")
        }
        .alert("Couldn’t move DevCommand to Trash", isPresented: $uninstallFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your settings and login item are unchanged. Check that the app is on a writable disk.")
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

    private func uninstall() {
        do {
            try SettingsBuild.current.uninstall { url in
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } finish: { bundleID in
                LoginItem.setEnabled(false)
                UserDefaults.standard.removePersistentDomain(forName: bundleID)
                NSApp.terminate(nil)
            }
        } catch {
            uninstallFailed = true
        }
    }
}
