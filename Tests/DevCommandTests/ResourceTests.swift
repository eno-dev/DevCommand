import XCTest
import SwiftUI
@testable import DevCommand

final class ResourceTests: XCTestCase {
    func testNestedPackageKeepsRepositoryTitleAndBranchRoot() throws {
        let repo = "/dev/accounts"
        let web = repo + "/apps/web"
        let roots = ResourceRoots(repositories: [repo], projects: [repo, web])
        let loads = CommandCenter.loads("1 15 220 /bin/node", paths: [1:web], roots: roots.matching)
        let row = try XCTUnwrap(loads.first)
        XCTAssertEqual(row.id, web)
        let location = roots.location(for: row.id)
        XCTAssertEqual(location.title, "accounts / web")
        XCTAssertEqual(location.checkoutPath, repo)
    }

    func testSeparateAgentCheckoutsBeforeStorageScan() throws {
        let repo = "/dev/Example"
        let claude = repo + "/.claude/worktrees/fix"
        let codex = NSHomeDirectory() + "/.codex/worktrees/1234/Example"
        let result = CommandCenter.loads("""
        1 24.5 512 node
        2 8.5 1024 /bin/claude
        3 12 400 /usr/local/bin/codex
        4 400 1234 node
        """, paths: [1:repo, 2:claude + "/src", 3:codex + "/src", 4:"/dev/ExampleTwo"],
        roots: [repo])
        XCTAssertEqual(result.map(\.id), [repo, codex, claude])
        XCTAssertEqual(result.first?.count, 1)
        XCTAssertEqual(result.first?.agents, [])
    }

    func testOneSamplePerPIDAndComponentBoundary() throws {
        let result = CommandCenter.loads("""
        21 242.1 800 /opt/homebrew/bin/node
        21 242.1 800 /opt/homebrew/bin/node
        22 3 50 /bin/codex
        23 15 500 /bin/codex
        """, paths: [21:"/dev/api", 22:"/dev/api/.claude/worktrees-old/skip", 23:"/dev/api-archive"],
        roots: ["/dev/api"])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.count, 2)
        XCTAssertEqual(result.first?.memory, 850 * 1024)
    }

    func testProcessAttributionAndMeaningfulLabels() throws {
        let checkout = "/dev/accounts/.claude/worktrees/payments"
        let web = checkout + "/apps/web"
        let result = CommandCenter.loads("""
        11 100 1024 /bin/node
        12 3 512 /bin/codex
        13 25 2048 /bin/node
        14 1 512 /bin/codex
        """, paths: [11:web, 12:web, 13:web, 14:web], roots: ["/dev/accounts", web])
        let row = try XCTUnwrap(result.first)
        XCTAssertEqual(row.id, web)
        XCTAssertEqual(row.agentSummary, "Codex ×2")
        XCTAssertEqual(row.processGroups.first?.name, "node")
        XCTAssertEqual(row.processGroups.first?.cpu, 125)
        XCTAssertEqual(row.processGroups.first?.items.map(\.id), [11, 13])
        let location = ResourceLocation(path: web)
        XCTAssertEqual(location.title, "accounts / web")
        XCTAssertEqual(location.context, "Claude · payments")
        XCTAssertEqual(location.checkoutPath, checkout)
    }

    func testHistoryOnlyMarksSustainedLoadAndDropsDisjointSamples() {
        var history = CPUHistory()
        let now = Date()
        history.record(200, at: now)
        history.record(175, at: now.addingTimeInterval(8))
        XCTAssertFalse(history.sustained)
        history.record(130, at: now.addingTimeInterval(16))
        XCTAssertTrue(history.sustained)
        history.record(95, at: now.addingTimeInterval(24))
        XCTAssertFalse(history.sustained)
        history.record(100, at: now.addingTimeInterval(90))
        XCTAssertEqual(history.values, [100])
        for i in 1...30 { history.record(10, at: now.addingTimeInterval(Double(90 + i))) }
        XCTAssertEqual(history.values.count, 12)
    }

    func testAutomaticSizesOnlyForKnownProjectLocationsAndRespectTTL() {
        let roots = ["/dev/accounts"]
        XCTAssertTrue(ResourceLocation.knownProject("/dev/accounts/.claude/worktrees/test/apps/web", roots: roots))
        XCTAssertTrue(ResourceLocation.knownProject(NSHomeDirectory() + "/.codex/worktrees/run/accounts", roots: roots))
        for path in ["/dev/accounts-bak", "/dev/accounts/../private", "/", NSHomeDirectory(), "/tmp", NSHomeDirectory() + "/.codex/worktrees/run/another"] {
            XCTAssertFalse(ResourceLocation.knownProject(path, roots: roots))
        }
        let now = Date()
        let sample = FolderSize(date: now, bytes: 420, sharedInstall: false, nestedWorktrees: 1)
        XCTAssertFalse(sample.needsRefresh(at: now.addingTimeInterval(8)))
        XCTAssertTrue(sample.needsRefresh(at: now.addingTimeInterval(300)))
    }

    @MainActor func testResourceExpansionRenders() throws {
        _ = NSApplication.shared
        let path = "/dev/example-api/.claude/worktrees/feature-demo"
        let now = Date()
        var trend = CPUHistory()
        for (i, cpu) in [70, 22, 186, 140, 150, 242].enumerated() {
            trend.record(Double(cpu), at: now.addingTimeInterval(Double(i * 8)))
        }
        let model = try XCTUnwrap(CommandCenter.loads("""
        1 129.1 2015000 /bin/node
        2 106.0 1765000 /bin/node
        3 7.0 257000 /bin/mongod
        """, paths: [1:path, 2:path, 3:path], roots: ["/dev/example-api"]).first)
        let disk = FolderSize(date: now, bytes: 44_548_096, sharedInstall: true, nestedWorktrees: 0)
        let row = ResourceRow(row: model, location: ResourceLocation(path: path, branch: "feat/catalog"),
                              history: trend, disk: disk, allowed: true, measuring: nil, expanded: true, toggle: {}, measure: {})
        for appearance in [NSAppearance.Name.darkAqua, .aqua] {
            let view = NSHostingView(rootView: row.padding(16).frame(width: 506).background(Color(nsColor: .windowBackgroundColor)))
            view.appearance = NSAppearance(named: appearance)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(view.bounds.height, 180)
            XCTAssertLessThan(view.bounds.height, 400)
            XCTAssertEqual(view.bounds.width, 506)
            if let dir = ProcessInfo.processInfo.environment["DEVCOMMAND_SNAPSHOTS"] {
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/resource-" + appearance.rawValue + ".png"))
            }
        }
    }
}
