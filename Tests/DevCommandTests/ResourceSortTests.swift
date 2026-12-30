import XCTest
@testable import DevCommand

final class ResourceSortTests: XCTestCase {
    private func makeRow(_ path: String, cpu: Double = 0, memory: Int64 = 0,
                         bytes: Int64? = nil, idle: Bool = false) -> ResourceTableRow {
        let load = ProjectLoad(id: path, cpu: cpu, memory: memory, count: idle ? 0 : 1)
        return ResourceTableRow(load: load, location: ResourceLocation(path: path), disk: bytes.map {
            FolderSize(date: Date(), bytes: $0, sharedInstall: false, nestedWorktrees: 0)
        })
    }

    func testCPUDefaultAndChangingDirectionWithMissingValues() {
        let rows = [makeRow("/idle", idle: true), makeRow("/slow", cpu: 0),
                    makeRow("/fast", cpu: 244.3), makeRow("/other", cpu: 42)]
        var sort = ResourceSort()
        XCTAssertEqual(sort.column, .cpu)
        XCTAssertFalse(sort.ascending)
        XCTAssertEqual(sort.ordered(rows).map(\.id), ["/fast", "/other", "/slow", "/idle"])
        sort.select(.cpu)
        XCTAssertTrue(sort.ascending)
        XCTAssertEqual(sort.ordered(rows).map(\.id), ["/slow", "/other", "/fast", "/idle"])
        sort.select(.memory)
        sort.select(.cpu)
        XCTAssertFalse(sort.ascending)
    }

    func testMemoryUsesRawBytesAndTracksNewSamples() {
        var sort = ResourceSort()
        sort.select(.memory)
        let big = makeRow("/app", memory: 1_120_000_000)
        let small = makeRow("/web", memory: 920_000_000)
        let idle = makeRow("/idle", idle: true)
        XCTAssertEqual(sort.ordered([idle, small, big]).map(\.id), ["/app", "/web", "/idle"])
        let update = makeRow("/web", memory: 2_100_000_000)
        XCTAssertEqual(sort.ordered([big, idle, update]).map(\.id), ["/web", "/app", "/idle"])
        sort.select(.memory)
        XCTAssertEqual(sort.ordered([idle, update, big]).map(\.id), ["/app", "/web", "/idle"])
    }

    func testProjectUsesDisplayedNameAndWorktreeContextInNaturalOrder() {
        let ten = makeRow("/a/Atlas/.claude/worktrees/issue-10")
        let two = makeRow("/z/Atlas/.claude/worktrees/issue-2")
        let other = makeRow("/b/Bravo")
        let rows = [other, ten, two]
        var sort = ResourceSort()
        sort.select(.project)
        XCTAssertTrue(sort.ascending)
        XCTAssertEqual(sort.ordered(rows).map(\.id), [two.id, ten.id, other.id])
        sort.select(.project)
        XCTAssertEqual(sort.ordered(rows).map(\.id), [other.id, ten.id, two.id])
    }

    func testDiskOrdersIdleSizesAndKeepsUnavailableAndPendingLastBothWays() {
        let pending = makeRow("/pending")
        let failed = ResourceTableRow(load: ProjectLoad(id: "/failed"), location: ResourceLocation(path: "/failed"),
                                      disk: FolderSize(date: Date(), bytes: nil, sharedInstall: false, nestedWorktrees: 0))
        let rows = [pending, makeRow("/empty", bytes: 0), failed, makeRow("/large", bytes: 9_300_000_000, idle: true)]
        var sort = ResourceSort()
        sort.select(.disk)
        XCTAssertEqual(sort.ordered(rows).map(\.id), ["/large", "/empty", "/failed", "/pending"])
        sort.select(.disk)
        XCTAssertEqual(sort.ordered(rows).map(\.id), ["/empty", "/large", "/failed", "/pending"])
    }

    func testIdenticalNamesAndNumbersUseAStablePathTieBreak() {
        let rows = [makeRow("/z/app", bytes: 1), makeRow("/a/app", bytes: 1)]
        var sort = ResourceSort()
        for column in ResourceSort.Column.allCases {
            sort.select(column)
            XCTAssertEqual(sort.ordered(rows).map(\.id), ["/a/app", "/z/app"])
            XCTAssertEqual(sort.ordered(rows.reversed()).map(\.id), ["/a/app", "/z/app"])
        }
    }

    func testDiskSortFindsUnseenProjectsWithoutMeasuringUnrelatedFolders() {
        let now = Date()
        let recent = FolderSize(date: now, bytes: 42, sharedInstall: false, nestedWorktrees: 0)
        let old = FolderSize(date: .distantPast, bytes: 10, sharedInstall: false, nestedWorktrees: 0)
        let paths = ["/unknown", "/other", "/visible", "/stale"]
        var sort = ResourceSort()
        func next(_ disk: [String: FolderSize]) -> String? {
            sort.nextMeasurement(visible: ["/visible", "/stale"], matching: paths, disk: disk,
                                 now: now, allowed: { $0 != "/unknown" })
        }
        XCTAssertNil(next(["/visible":recent, "/stale":recent]))
        sort.select(.disk)
        XCTAssertEqual(next(["/stale": old]), "/visible")
        XCTAssertEqual(next(["/visible": recent, "/stale": old]), "/other")
        XCTAssertEqual(next(["/visible": recent, "/stale": old, "/other":recent]), "/stale")
        XCTAssertNil(next(["/visible": recent, "/stale": recent, "/other":recent]))
    }
}
