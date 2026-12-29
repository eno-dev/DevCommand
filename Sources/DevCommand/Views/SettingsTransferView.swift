import SwiftUI
import UniformTypeIdentifiers

struct SettingsTransferView: View {
    @ObservedObject var settings: SettingsStore
    @State private var preview: SettingsTransfer?
    @State private var feedback: String?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s10) {
            Text("Move your layout, remembered filters and supported app choices between Macs. Folders, shortcuts, privacy and storage rules stay on this Mac.")
                .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.s8) {
                Button(action: exportPreferences) {
                    Label("Export…", systemImage: "square.and.arrow.up")
                }
                Button(action: reviewPreferences) {
                    Label("Import…", systemImage: "square.and.arrow.down")
                }
                if let feedback {
                    Label(feedback, systemImage: "checkmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $preview) { transfer in
            ImportReview(transfer: transfer) {
                transfer.apply(to: settings)
                feedback = "Preferences imported"
            }
        }
    }

    private func exportPreferences() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "DevCommand Preferences.json"
        panel.prompt = "Export"
        feedback = nil
        failure = nil
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsTransfer.export(settings).write(to: url, options: .atomic)
            feedback = "Preferences exported"
        } catch {
            failure = "Couldn’t save the file. Choose a writable folder and try again."
        }
    }

    private func reviewPreferences() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Review"
        feedback = nil
        failure = nil
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            preview = try SettingsTransfer(contentsOf: url)
        } catch let error as SettingsTransfer.Failure {
            failure = error.localizedDescription
        } catch {
            failure = "Couldn’t read the file. Check its permissions and try again."
        }
    }
}

private struct ImportReview: View {
    let transfer: SettingsTransfer
    let apply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s14) {
            Text("Import preferences?").font(.title2.weight(.semibold))
            Text("This replaces your panel and tool order, visibility and display preferences.")
                .font(.callout).foregroundStyle(.secondary)
            SettingsGroup {
                LabeledContent("Appearance", value: transfer.appearance.rawValue.capitalized)
                LabeledContent("Density", value: transfer.density.rawValue.capitalized)
                LabeledContent("Opening panel", value: transfer.openingPanel?.rawValue ?? "Last used")
                LabeledContent("Panels", value: "\(transfer.visiblePanels) visible")
                LabeledContent("Tools", value: "\(transfer.enabledTools) enabled")
                LabeledContent("Remember filters", value: transfer.remembersFilters ? "Yes" : "No")
                LabeledContent("Editor", value: transfer.editorApp ?? "Keep current")
                LabeledContent("Terminal", value: transfer.terminalApp ?? "Keep current")
            }
            Text("Only supported apps installed on this Mac can replace your defaults.")
                .font(Theme.rowSubtitle).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") {
                    apply()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.s20).frame(width: 412)
    }
}
