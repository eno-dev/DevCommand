import SwiftUI

struct SettingsHeading: View {
    let page: SettingsPage
    var caption: String? = nil
    var count: String? = nil
    var restoreOrder: (() -> Void)? = nil
    @State private var confirmingRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s4) {
            HStack(alignment: .firstTextBaseline) {
                Text(page.rawValue).font(.system(size: 21, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let count {
                    Text(count).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let caption {
                HStack(alignment: .firstTextBaseline) {
                    Text(caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let restoreOrder {
                        Spacer(minLength: Theme.s4)
                        Button("Restore Order…") { confirmingRestore = true }
                            .buttonStyle(.link).fixedSize()
                            .confirmationDialog("Restore the default \(page == .panels ? "panel" : "tool") order?",
                                                isPresented: $confirmingRestore, titleVisibility: .visible) {
                                Button("Restore Order", action: restoreOrder)
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("This keeps your current visibility settings.")
                            }
                    }
                }
                .font(.callout)
            }
        }
    }
}

/// AppKit owns the switch's input, focus ring and accessibility. Paint only its track
/// and thumb so neither an inactive window nor the system accent can hide the state.
struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool
    var showsTitle = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        HStack(spacing: Theme.s8) {
            if showsTitle {
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { if isEnabled { isOn.toggle() } }
                    .accessibilityHidden(true)
            }
            Toggle(title, isOn: $isOn)
                .labelsHidden().toggleStyle(.switch).fixedSize()
                .tint(Theme.action)
                .accessibilityLabel(title)
                .overlay {
                    track.allowsHitTesting(false).accessibilityHidden(true)
                }
        }
        .opacity(isEnabled ? 1 : 0.55)
    }

    private var track: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let thumb = max(height - 4, width * 0.56)
            Capsule()
                .fill(isOn ? Theme.action : Color(nsColor: .systemGray))
                .overlay(alignment: isOn ? .leading : .trailing) {
                    if differentiate {
                        Image(systemName: isOn ? "checkmark" : "minus")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: width - thumb)
                    }
                }
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(.white).frame(width: thumb)
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                        .padding(2)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isOn)
        }
    }
}

extension View {
    func settingsSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return background(Theme.accent.opacity(0.05), in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline))
    }
}

struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s8) {
            if let title {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: Theme.s12) {
                content()
            }
            .padding(Theme.s14).frame(maxWidth: .infinity, alignment: .leading)
            .settingsSurface()
            .labeledContentStyle(SettingsRowStyle())
        }
    }
}

private struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Theme.s12) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

struct SettingsKey: View {
    let keys: String

    var body: some View {
        Text(keys).font(.system(size: 11, weight: .medium)).monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.s6).frame(minWidth: 32, minHeight: 21)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
    }
}
