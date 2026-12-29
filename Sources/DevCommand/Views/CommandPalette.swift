import SwiftUI

struct CommandPalette: View {
    struct Item {
        let title: String
        let icon: String
        let group: String
        let run: () -> Void
        init(_ title: String, _ icon: String, _ group: String, run: @escaping () -> Void) {
            self.title = title
            self.icon = icon
            self.group = group
            self.run = run
        }
    }
    let sections: [DeckSection]
    let go: (DeckSection, String) -> Void
    let preferences: () -> Void
    let close: () -> Void
    @ObservedObject private var settings = SettingsStore.shared
    @State private var projects: [DevProject] = []
    @State private var query = ""
    @State private var cursor = 0
    @FocusState private var focused: Bool

    private var commands: [Item] {
        var items = sections.enumerated().map { index, section in
            Item(section.rawValue, section.icon, "⌘\(index + 1)") { go(section, "") }
        }
        if sections.contains(.storage) {
            items.append(Item("Scan storage", "externaldrive", "Read only") {
                go(.storage, "Overview")
                Task { await StorageMonitor.shared.scan() }
            })
            items.append(Item("Review dependencies", "shippingbox", "Storage") { go(.storage,"Installs") })
            items.append(Item("Storage rules", "slider.horizontal.3", "Storage") { go(.storage,"Rules") })
            if !sections.contains(.worktrees) {
                items.append(Item("Worktrees", "arrow.triangle.branch", "Storage") { go(.storage,"Git") })
            }
        }
        items.append(Item("Settings", "gearshape", "⌘,") { preferences() })
        if sections.contains(.tools) {
            for tool in settings.orderedTools() where settings.toolEnabled(tool) {
                items.append(Item(tool.title, tool.icon, tool.category.rawValue) { go(.tools, tool.title) })
            }
        }
        if sections.contains(.projects) {
            for project in projects {
                items.append(Item(project.name, project.kind.icon, "Project") { go(.projects, project.name) })
                items.append(Item("Open \(project.name) in Terminal", "terminal", "Project") {
                    Task { await Launch.terminal(at: project.path) }
                })
                items.append(Item("Reveal \(project.name)", "folder", "Finder") {
                    Task { await Launch.reveal(project.path) }
                })
            }
        }
        return items.enumerated().compactMap { i, item -> (Int,Int,Item)? in
            guard let score = CommandCenter.rank(item.title + " " + item.group, query: query) else { return nil }
            return (score,i,item)
        }.sorted { ($0.0,$0.1) < ($1.0,$1.1) }.map { $0.2 }
    }

    var body: some View {
        let matches = commands
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search actions, tools and projects", text: $query)
                    .textFieldStyle(.plain).focused($focused).font(.system(size: 16))
                    .onSubmit { if matches.indices.contains(cursor) { choose(matches[cursor]) } }
                    .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
                    .onKeyPress(.downArrow) { cursor = max(0,min(matches.count - 1, cursor + 1)); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                Button("Esc", action: close).controlSize(.small)
            }.padding(16)
            Divider()
            if matches.isEmpty {
                EmptyStateView(icon: "magnifyingglass", title: "No matches", subtitle: "Try a tool, panel or project name.")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches.indices, id: \.self) { index in
                                let item = matches[index]
                                Button { choose(item) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon).frame(width: 22).foregroundStyle(Theme.accent)
                                        Text(verbatim: item.title).lineLimit(1)
                                        Spacer()
                                        Text(item.group).font(.caption).foregroundStyle(.secondary)
                                        if cursor == index { Image(systemName: "return").font(.caption) }
                                    }.padding(10).background(cursor == index ? Theme.accent.opacity(0.15) : .clear,
                                                            in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                                }.buttonStyle(.plain).id(index)
                            }
                        }.padding(8)
                    }.onChange(of: cursor) { _, index in proxy.scrollTo(index) }
                    .onChange(of: query) { _, _ in cursor = 0; proxy.scrollTo(0) }
                }
            }
            Divider()
            HStack {
                Text("↑ ↓  Navigate     ↵  Open")
                Spacer()
                Text("\(matches.count) results")
            }.font(.caption).foregroundStyle(.secondary).padding(12)
        }
        .onAppear { focused = true }
        .task { projects = await ProjectService.scan(roots: settings.devRoots) }
    }

    private func choose(_ item: Item) { close(); item.run() }
}
