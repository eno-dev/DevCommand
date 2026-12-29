import SwiftUI

enum StorageAgentFilter: String, CaseIterable, Codable {
    case all = "All", claude = "Claude", codex = "Codex", git = "Git"
}

/// Only display options belong here. Queries, selections and cleanup policy stay separate.
struct FilterPreferences: Codable, Equatable {
    var remember = false
    var includeIdle = false
    var hideSystem = true
    var storageAgent = StorageAgentFilter.all
    var eligibleOnly = false
}

extension FilterPreferences {
    private static let key = "panelFilterPreferences"

    init(layoutDefaults defaults: UserDefaults) {
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Self.self, from: data), saved.remember {
            self = saved
        } else {
            // Keep the previous Ports preference intact when remembering is off.
            self.init(hideSystem: defaults.object(forKey: "hideSystemPorts") as? Bool ?? true)
        }
    }

    func save(to defaults: UserDefaults) {
        let saved = remember ? self : FilterPreferences()
        if let data = try? JSONEncoder().encode(saved) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// Each panel gets its own transient set when persistence is off. Picking a filter
/// then only changes that view, so navigating away drops its temporary choices.
@MainActor
@propertyWrapper
struct PanelFilters: DynamicProperty {
    @ObservedObject private var settings = SettingsStore.shared
    @State private var session = FilterPreferences(hideSystem: Preferences.hideSystemPorts)

    var wrappedValue: FilterPreferences {
        get { settings.filters.remember ? settings.filters : session }
        nonmutating set {
            if settings.filters.remember { settings.filters = newValue }
            else { session = newValue }
        }
    }

    var projectedValue: Binding<FilterPreferences> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}
