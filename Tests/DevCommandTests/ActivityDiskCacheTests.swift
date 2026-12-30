import XCTest
@testable import DevCommand

final class ActivityDiskCacheTests: XCTestCase {
    private func sample(_ date: Date, bytes: Int64? = 42) -> FolderSize {
        FolderSize(date: date, bytes: bytes, sharedInstall: false, nestedWorktrees: 0)
    }

    @MainActor func testExpiredWorktreesDropOutButCurrentRowsKeepTheirSizes() {
        let monitor = ActivityMonitor()
        let now = Date()
        let active = "/dev/app/.claude/worktrees/active"
        let idle = "/dev/app"
        monitor.projects = [DevProject(name: "app", path: idle, kind: .web, hasIOS: false, hasPods: false,
                                       supportsTV: false, framework: nil, devScript: nil, bundleID: nil,
                                       packageManager: .npm, scripts: [])]
        monitor.disk = [
            active: sample(.distantPast),
            idle: sample(.distantPast),
            "/dev/app/.claude/worktrees/gone": sample(.distantPast),
            "/demo/.codex/worktrees/failed/app": sample(now.addingTimeInterval(-90), bytes: nil),
            "/demo/.codex/worktrees/recent/app": sample(now.addingTimeInterval(-90))
        ]

        monitor.loads = [ProjectLoad(id: active)]

        XCTAssertEqual(Set(monitor.disk.keys), [active, idle, "/demo/.codex/worktrees/recent/app"])
        XCTAssertEqual(monitor.disk[active]?.bytes, 42)
        XCTAssertEqual(monitor.disk[idle]?.bytes, 42)
        monitor.loads = []
        XCTAssertNil(monitor.disk[active])
    }

    @MainActor func testWorktreeChurnCapsInactiveEntriesWithoutEvictingActiveRows() {
        let monitor = ActivityMonitor()
        let now = Date()
        let active = (0..<140).map { ProjectLoad(id: "/dev/app/.claude/worktrees/task-\($0)") }
        for row in active { monitor.disk[row.id] = sample(now.addingTimeInterval(-200)) }
        for i in 0..<200 {
            monitor.disk["/demo/.codex/worktrees/\(i)/app"] = sample(now.addingTimeInterval(-Double(i)))
        }

        monitor.loads = active

        XCTAssertEqual(monitor.disk.count, active.count + 128)
        XCTAssertTrue(active.allSatisfy { monitor.disk[$0.id]?.bytes == 42 })
        XCTAssertNotNil(monitor.disk["/demo/.codex/worktrees/127/app"])
        XCTAssertNil(monitor.disk["/demo/.codex/worktrees/128/app"])
    }
}
