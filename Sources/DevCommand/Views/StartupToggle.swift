import ServiceManagement
import SwiftUI

struct StartupToggle: View {
    @Environment(\.controlActiveState) private var activeState
    @State private var registration = LoginItem.State(status: nil)

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s8) {
            SettingsSwitch(title: "Launch at login", isOn: Binding(
                get: { registration.isEnabled },
                set: { requested in
                    LoginItem.setEnabled(requested)
                    registration = LoginItem.current(requested: requested)
                }
            ))
            .disabled(!registration.canToggle)

            if let message = registration.message {
                HStack(spacing: Theme.s8) {
                    Text(message).font(Theme.rowSubtitle).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if registration.needsApproval {
                        Spacer(minLength: 0)
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                            .controlSize(.small)
                    }
                }
            }
        }
        .onChange(of: activeState, initial: true) { _, _ in
            // The user may have changed approval while System Settings was in front.
            registration = LoginItem.current()
        }
    }
}
