import Foundation

struct ResourceTableRow: Identifiable {
    let load: ProjectLoad
    let location: ResourceLocation
    let disk: FolderSize?
    var id: String { load.id }
}

struct ResourceSort {
    enum Column: String, CaseIterable {
        case project = "Project"
        case cpu = "CPU"
        case memory = "Memory"
        case disk = "Disk"
    }

    private(set) var column = Column.cpu
    private(set) var ascending = false

    mutating func select(_ next: Column) {
        ascending = next == column ? !ascending : next == .project
        column = next
    }

    func ordered(_ rows: [ResourceTableRow]) -> [ResourceTableRow] {
        rows.sorted { a, b in
            // Unknown readings stay below measured values, including measured zeroes.
            func before<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool {
                if lhs == rhs { return a.id < b.id }
                guard let lhs else { return false }
                guard let rhs else { return true }
                return ascending ? lhs < rhs : lhs > rhs
            }
            switch column {
            case .project:
                let x = a.location, y = b.location
                var result = x.title.localizedStandardCompare(y.title)
                if result == .orderedSame {
                    let secondary = x.context ?? x.branch ?? ""
                    result = secondary.localizedStandardCompare(y.context ?? y.branch ?? "")
                }
                if result == .orderedSame { return a.id < b.id }
                return result == (ascending ? .orderedAscending : .orderedDescending)
            case .cpu:
                return before(a.load.count > 0 ? a.load.cpu : nil, b.load.count > 0 ? b.load.cpu : nil)
            case .memory:
                return before(a.load.count > 0 ? a.load.memory : nil, b.load.count > 0 ? b.load.memory : nil)
            case .disk:
                return before(a.disk?.bytes, b.disk?.bytes)
            }
        }
    }

    func nextMeasurement(visible: Set<String>, matching: @autoclosure () -> [String],
                         disk: [String: FolderSize], now: Date = Date(), allowed: (String) -> Bool) -> String? {
        // Unknown disk sizes sort last. Include offscreen matches on explicit Disk sort,
        // or the largest folder might never scroll into view to get measured.
        let paths = column == .disk ? matching() : visible.sorted()
        var unseen: String?
        var stale: String?
        for path in paths {
            if let size = disk[path] {
                guard size.needsRefresh(at: now), allowed(path) else { continue }
                if stale == nil || visible.contains(path) { stale = path }
            } else if allowed(path) {
                if visible.contains(path) { return path }
                if unseen == nil { unseen = path }
            }
        }
        return unseen ?? stale
    }
}
