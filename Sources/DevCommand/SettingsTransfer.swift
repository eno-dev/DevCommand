import Foundation

/// Decode into a reviewed, portable snapshot. Never merge a file into UserDefaults.
struct SettingsTransfer: Identifiable {
    private struct Snapshot: Codable {
        let version: Int
        let appearance: String
        let density: String
        let openingPanel: String?
        let filters: FilterPreferences
        let sectionOrder, enabledSections, toolOrder, enabledTools: [String]
        let editorApp, terminalApp: String?
    }

    enum Failure: LocalizedError {
        case invalid, unsupported, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalid: return "Choose a valid DevCommand preferences file."
            case .unsupported: return "This file uses a different preferences version."
            case .tooLarge: return "Preferences files must be 64 KB or smaller."
            }
        }
    }

    private static let limit = 65_536
    private let snapshot: Snapshot
    let id = UUID()
    let appearance: AppAppearance
    let density: DisplayDensity
    let openingPanel: DeckSection?
    let editorApp, terminalApp: String?
    var visiblePanels: Int { snapshot.enabledSections.count }
    var enabledTools: Int { snapshot.enabledTools.count }
    var remembersFilters: Bool { snapshot.filters.remember }

    @MainActor static func export(_ settings: SettingsStore) throws -> Data {
        let panels = settings.orderedSections().map(\.rawValue)
        let tools = settings.orderedTools().map(\.rawValue)
        let file = Snapshot(
            version: 1, appearance: settings.appearance.rawValue, density: settings.density.rawValue,
            openingPanel: settings.openingPanel.flatMap { settings.sectionEnabled($0) ? $0.rawValue : nil },
            filters: settings.filters.remember ? settings.filters : FilterPreferences(),
            sectionOrder: panels, enabledSections: panels.filter(settings.enabledSections.contains),
            toolOrder: tools, enabledTools: tools.filter(settings.enabledTools.contains),
            editorApp: EditorApps.installed().first { $0.name == settings.editorApp }?.name,
            terminalApp: TerminalApps.installed().first { $0.name == settings.terminalApp }?.name
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(file)
    }

    init(contentsOf url: URL) throws {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Failure.invalid
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try self.init(data: handle.read(upToCount: Self.limit + 1) ?? Data())
    }

    init(data: Data) throws {
        guard data.count <= Self.limit else { throw Failure.tooLarge }
        guard let file = try? JSONDecoder().decode(Snapshot.self, from: data) else { throw Failure.invalid }
        guard file.version == 1 else { throw Failure.unsupported }
        guard let appearance = AppAppearance(rawValue: file.appearance),
              let density = DisplayDensity(rawValue: file.density),
              Self.valid(file.sectionOrder, file.enabledSections, DeckSection.allCases.map(\.rawValue)),
              Self.valid(file.toolOrder, file.enabledTools, DevTool.allCases.map(\.rawValue)),
              file.openingPanel.map(file.enabledSections.contains) ?? true else { throw Failure.invalid }
        self.snapshot = file
        self.appearance = appearance
        self.density = density
        openingPanel = file.openingPanel.flatMap(DeckSection.init(rawValue:))
        // Launch uses these names to open projects and command files. Only accept known apps
        // discovered locally for the correct role. Never resolve a path supplied by the file.
        editorApp = EditorApps.installed().first { $0.name == file.editorApp }?.name
        terminalApp = TerminalApps.installed().first { $0.name == file.terminalApp }?.name
    }

    private static func valid(_ order: [String], _ enabled: [String], _ known: [String]) -> Bool {
        order.count == known.count && Set(order) == Set(known)
            && Set(enabled).count == enabled.count && Set(enabled).isSubset(of: known)
    }

    @MainActor func apply(to settings: SettingsStore) {
        settings.sectionOrder = snapshot.sectionOrder
        settings.toolOrder = snapshot.toolOrder
        settings.enabledSections = Set(snapshot.enabledSections)
        settings.enabledTools = Set(snapshot.enabledTools)
        settings.openingPanel = openingPanel
        settings.appearance = appearance
        settings.density = density
        if remembersFilters { settings.filters = snapshot.filters }
        else { settings.filters.remember = false }
        if let editorApp { settings.editorApp = editorApp }
        if let terminalApp { settings.terminalApp = terminalApp }
    }
}
