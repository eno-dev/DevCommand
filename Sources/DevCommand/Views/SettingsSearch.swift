import SwiftUI

/// Search only known settings and command names, never paths, clipboard data or saved queries.
struct SettingsSearch: Identifiable {
    let page: SettingsPage
    let key: String
    let title: String
    let terms: String
    let icon: String
    var id: String { page.rawValue + "/" + key }

    init(_ page: SettingsPage, _ key: String, _ title: String, _ terms: String = "", icon: String? = nil) {
        self.page = page
        self.key = key
        self.title = title
        self.terms = terms
        self.icon = icon ?? page.icon
    }

    static func results(_ query: String, build: SettingsBuild = .current) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var items: [Self] = [
            Self(.menuBar, "density", "List density", "rows spacing compact comfortable layout"),
            Self(.menuBar, "opening", "Opening panel", "default start last used home"),
            Self(.menuBar, "filters", "Remember filters", "include idle hide system ports storage installs agent eligible only"),
            Self(.general, "appearance", "Appearance", "theme dark light system"),
            Self(.general, "launch", "Launch at login", "startup login items"),
            Self(.general, "shortcut", "Keyboard shortcuts", "global hotkey command palette"),
            Self(.general, "privacy", "Show public IP automatically", "privacy network ipify opendns"),
            Self(.workspace, "editor", "Default editor", "app ide"),
            Self(.workspace, "terminal", "Default terminal", "app shell"),
            Self(.workspace, "folders", "Development folders", "root project add remove directories"),
            Self(.workspace, "transfer", "Transfer preferences", "import export json backup restore settings"),
            Self(.about, "version", "DevCommand version", "build"),
            Self(.about, "help", "Help", "user guide issues github")
        ]
        if !build.isPreview { items.append(Self(.about, "updates", "Check for Updates")) }
        if build.canUninstall { items.append(Self(.about, "uninstall", "Uninstall DevCommand")) }
        items += DeckSection.allCases.map {
            Self(.panels, $0.id, $0.rawValue, "panel show hide order visibility", icon: $0.icon)
        }
        items += DevTool.allCases.map {
            Self(.tools, $0.id, $0.title, $0.subtitle + " enable disable order", icon: $0.icon)
        }
        let matches = items.filter { item in
            let text = [item.title, item.page.rawValue, item.terms].joined(separator: " ")
            return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
        // Prefer a direct title match when pressing Return.
        let title = words.joined(separator: " ")
        return matches.filter { $0.title.localizedCaseInsensitiveContains(title) }
             + matches.filter { !$0.title.localizedCaseInsensitiveContains(title) }
    }
}

struct SettingsResults: View {
    let results: [SettingsSearch]
    let select: (SettingsSearch) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s16) {
            Text("Search results").font(.system(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if results.isEmpty {
                ContentUnavailableView("No matching settings", systemImage: "magnifyingglass",
                                       description: Text("Try a panel, tool or preference name."))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(results) { item in
                            Button { select(item) } label: {
                                HStack(spacing: Theme.s10) {
                                    Image(systemName: item.icon).frame(width: 18).foregroundStyle(.secondary)
                                    Text(item.title).font(.body.weight(.medium))
                                    Spacer()
                                    Text(item.page.rawValue).font(.callout).foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, Theme.s14).frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if item.id != results.last?.id { Divider().padding(.leading, 42) }
                        }
                    }
                    .settingsSurface()
                }
            }
        }
    }
}

private struct SearchTarget: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var settingsTarget: String? {
        get { self[SearchTarget.self] }
        set { self[SearchTarget.self] = newValue }
    }
}

private struct SettingsAnchor: ViewModifier {
    let key: String
    @Environment(\.settingsTarget) private var target

    func body(content: Content) -> some View {
        content.background {
            if key == target {
                RoundedRectangle(cornerRadius: 8).fill(Theme.action.opacity(0.14))
                    .padding(-4)
            }
        }.id(key)
    }
}

extension View {
    func settingsAnchor(_ key: String) -> some View { modifier(SettingsAnchor(key: key)) }
}
