import SwiftUI

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var nativeAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Shared, persisted settings — which panels/tools are enabled, their order, plus general prefs.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore(layoutDefaults: .standard)

    @Published var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var density: DisplayDensity {
        didSet { defaults.set(density.rawValue, forKey: Keys.density) }
    }
    @Published var openingPanel: DeckSection? {
        didSet { defaults.set(openingPanel?.rawValue, forKey: Keys.openingPanel) }
    }
    @Published var filters: FilterPreferences {
        didSet { filters.save(to: defaults) }
    }
    @Published var enabledSections: Set<String> {
        didSet {
            defaults.set(Array(enabledSections), forKey: Keys.sections)
            if let openingPanel, !sectionEnabled(openingPanel) { self.openingPanel = nil }
        }
    }
    @Published var enabledTools: Set<String> {
        didSet { defaults.set(Array(enabledTools), forKey: Keys.tools) }
    }
    @Published var sectionOrder: [String] {
        didSet { defaults.set(sectionOrder, forKey: Keys.sectionOrder) }
    }
    @Published var toolOrder: [String] {
        didSet { defaults.set(toolOrder, forKey: Keys.toolOrder) }
    }
    @Published var devRoots: [String] {
        didSet { Preferences.devRoots = devRoots }
    }
    @Published var favoritePaths: [String] {
        didSet { Preferences.favoriteProjects = favoritePaths }
    }
    @Published var editorApp: String {
        didSet { defaults.set(editorApp, forKey: Preferences.editorKey) }
    }
    @Published var terminalApp: String {
        didSet { defaults.set(terminalApp, forKey: Preferences.terminalKey) }
    }
    @Published var showPublicIP: Bool {
        didSet { Preferences.showPublicIP = showPublicIP }
    }
    /// The global shortcut that opens the popover. Setting it re-registers with the system;
    /// `hotKeyRejected` reports when the system wouldn't take the combination.
    @Published var hotKey: HotKey? {
        didSet {
            Preferences.hotKey = hotKey
            hotKeyRejected = !GlobalHotKey.shared.apply(hotKey)
        }
    }
    @Published private(set) var hotKeyRejected = false

    private let defaults: UserDefaults
    private enum Keys {
        static let appearance = "appAppearance"
        static let density = "displayDensity"
        static let openingPanel = "openingPanel"
        static let sections = "enabledSections"
        static let tools = "enabledTools"
        static let sectionOrder = "sectionOrder"
        static let toolOrder = "toolOrder"
    }

    init(layoutDefaults: UserDefaults) {
        defaults = layoutDefaults
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init(rawValue:)) ?? .system
        density = defaults.string(forKey: Keys.density).flatMap(DisplayDensity.init(rawValue:)) ?? .comfortable
        filters = FilterPreferences(layoutDefaults: layoutDefaults)
        let allSections = DeckSection.allCases.map(\.rawValue)
        let defaultSections = DeckSection.allCases.filter { !$0.isOptIn }.map(\.rawValue)
        let allTools = DevTool.allCases.map(\.rawValue)
        enabledSections = Set((defaults.array(forKey: Keys.sections) as? [String]) ?? defaultSections)
        enabledTools = Set((defaults.array(forKey: Keys.tools) as? [String]) ?? allTools)
        sectionOrder = (defaults.array(forKey: Keys.sectionOrder) as? [String]) ?? allSections
        toolOrder = (defaults.array(forKey: Keys.toolOrder) as? [String]) ?? allTools
        devRoots = Preferences.devRoots
        favoritePaths = Preferences.favoriteProjects
        editorApp = defaults.string(forKey: Preferences.editorKey) ?? "Cursor"
        terminalApp = defaults.string(forKey: Preferences.terminalKey) ?? "Terminal"
        showPublicIP = Preferences.showPublicIP
        hotKey = Preferences.hotKey   // already registered at launch; observers don't fire in init

        // Panels/tools added in a later version appear enabled by default, unless they're opt-in.
        enabledSections.formUnion(defaultSections.filter { !sectionOrder.contains($0) })
        if let name = defaults.string(forKey: Keys.openingPanel), enabledSections.contains(name) {
            openingPanel = DeckSection(rawValue: name)
        }
        enabledTools.formUnion(allTools.filter { !toolOrder.contains($0) })
        sectionOrder = Self.reconciled(sectionOrder, defaults: allSections)
        toolOrder = Self.reconciled(toolOrder, defaults: allTools)
        // Property observers don't fire during init, so persist the reconciliation explicitly.
        defaults.set(sectionOrder, forKey: Keys.sectionOrder)
        defaults.set(toolOrder, forKey: Keys.toolOrder)
        defaults.set(Array(enabledSections), forKey: Keys.sections)
        defaults.set(Array(enabledTools), forKey: Keys.tools)
    }

    /// A stored order plus any ids added since it was saved. A new id goes right after the one
    /// that precedes it by default, so a new converter lands beside the other converters instead
    /// of at the very end, below the maintenance actions.
    nonisolated static func reconciled(_ stored: [String], defaults all: [String]) -> [String] {
        var order = stored
        for (index, id) in all.enumerated() where !order.contains(id) {
            let anchor = index > 0 ? order.firstIndex(of: all[index - 1]) : nil
            order.insert(id, at: index == 0 ? 0 : anchor.map { $0 + 1 } ?? order.endIndex)
        }
        return order
    }

    // MARK: Order (stored ids in user order; unknown ids dropped, new ones slotted in)

    func orderedSections() -> [DeckSection] {
        let known = sectionOrder.compactMap { DeckSection(rawValue: $0) }
        return known + DeckSection.allCases.filter { !known.contains($0) }
    }
    var visibleSections: [DeckSection] {
        orderedSections().filter { sectionEnabled($0) }
    }

    func panelToOpen(last: DeckSection?) -> DeckSection? {
        if let openingPanel, sectionEnabled(openingPanel) { return openingPanel }
        if let last, sectionEnabled(last) { return last }
        return visibleSections.first
    }

    func orderedTools() -> [DevTool] {
        let known = toolOrder.compactMap { DevTool(rawValue: $0) }
        return known + DevTool.allCases.filter { !known.contains($0) }
    }
    func moveSections(from: IndexSet, to: Int) {
        var arr = orderedSections().map(\.rawValue)
        arr.move(fromOffsets: from, toOffset: to)
        sectionOrder = arr
    }
    func moveTools(from: IndexSet, to: Int) {
        var arr = orderedTools().map(\.rawValue)
        arr.move(fromOffsets: from, toOffset: to)
        toolOrder = arr
    }

    func restorePanelOrder() { sectionOrder = DeckSection.allCases.map(\.rawValue) }
    func restoreToolOrder() { toolOrder = DevTool.allCases.map(\.rawValue) }

    // MARK: Enabled

    func sectionEnabled(_ section: DeckSection) -> Bool { enabledSections.contains(section.rawValue) }
    func toggleSection(_ section: DeckSection, _ on: Bool) {
        if on { enabledSections.insert(section.rawValue) } else { enabledSections.remove(section.rawValue) }
    }
    func toolEnabled(_ tool: DevTool) -> Bool { enabledTools.contains(tool.rawValue) }
    func toggleTool(_ tool: DevTool, _ on: Bool) {
        if on { enabledTools.insert(tool.rawValue) } else { enabledTools.remove(tool.rawValue) }
    }

    // MARK: Dev folders

    func addRoot(_ path: String) {
        guard !devRoots.contains(path) else { return }
        devRoots.append(path)
    }
    func removeRoot(_ path: String) {
        devRoots.removeAll { $0 == path }
        if devRoots.isEmpty { devRoots = [Preferences.defaultDevRoot] }  // never leave it empty
    }

    // MARK: Favorites

    func isFavorite(_ path: String) -> Bool { favoritePaths.contains(path) }

    func toggleFavorite(_ path: String) {
        if let index = favoritePaths.firstIndex(of: path) { favoritePaths.remove(at: index) }
        else { favoritePaths.append(path) }
    }

    /// Move `path` to sit just before `target` in the favorites order (drag-to-reorder).
    func moveFavorite(_ path: String, before target: String) {
        guard path != target, let from = favoritePaths.firstIndex(of: path) else { return }
        favoritePaths.remove(at: from)
        if let to = favoritePaths.firstIndex(of: target) { favoritePaths.insert(path, at: to) }
        else { favoritePaths.append(path) }
    }
}
