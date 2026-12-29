import SwiftUI

struct MenuBarSettings: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.s16) {
                SettingsHeading(page: .menuBar)
                SettingsGroup(title: "When the menu opens") {
                    LabeledContent("Opening panel") {
                        Picker("Opening panel", selection: $settings.openingPanel) {
                            Text("Last used").tag(DeckSection?.none)
                            Divider()
                            ForEach(settings.visibleSections) { item in
                                Text(item.rawValue).tag(Optional(item))
                            }
                        }
                        .labelsHidden().frame(width: 160)
                        .disabled(settings.visibleSections.isEmpty)
                    }
                    .settingsAnchor("opening")
                    Divider()
                    VStack(alignment: .leading, spacing: Theme.s6) {
                        SettingsSwitch(title: "Remember filters", isOn: $settings.filters.remember)
                        Text("Remembers Include idle, Hide system, Agent and Eligible only. Search text and cleanup selections aren’t saved.")
                            .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .settingsAnchor("filters")
                }
                SettingsGroup(title: "List density") {
                    HStack(spacing: Theme.s12) {
                        ForEach(DisplayDensity.allCases, id: \.self) { choice in
                            DensityOption(choice: choice, selected: $settings.density)
                        }
                    }
                    Text("Changes row spacing in the menu and in the Panels and Tools lists.")
                        .font(Theme.rowSubtitle).foregroundStyle(.secondary)
                }
                .settingsAnchor("density")
            }
        }
    }
}

/// Two previews at the same scale keep the effect visible even with a short list.
private struct DensityOption: View {
    let choice: DisplayDensity
    @Binding var selected: DisplayDensity

    var body: some View {
        let active = selected == choice
        Button { selected = choice } label: {
            VStack(spacing: Theme.s10) {
                VStack(spacing: choice == .compact ? 6 : 12) {
                    ForEach(0..<(choice == .compact ? 4 : 3), id: \.self) { index in
                        HStack(spacing: Theme.s6) {
                            RoundedRectangle(cornerRadius: 2).frame(width: 9, height: 9)
                            Capsule().frame(width: [74, 54, 88, 64][index], height: 5)
                            Spacer()
                            Capsule().frame(width: 26, height: 5)
                        }
                    }
                }
                .foregroundStyle(active ? Theme.action.opacity(0.7) : Color.secondary.opacity(0.52))
                .padding(.horizontal, Theme.s4).frame(height: 58).accessibilityHidden(true)
                HStack {
                    Text(choice.rawValue.capitalized).font(.body.weight(.medium))
                    Spacer()
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(active ? Theme.action : Color.secondary)
                }
            }
            .padding(Theme.s12).frame(maxWidth: .infinity)
            .background(active ? Theme.action.opacity(0.07) : Color(nsColor: .windowBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Theme.action : Theme.hairline,
                                                                    lineWidth: active ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.rawValue.capitalized)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
