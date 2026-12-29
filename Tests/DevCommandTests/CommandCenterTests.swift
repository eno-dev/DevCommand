import XCTest
@testable import DevCommand

final class CommandCenterTests: XCTestCase {
    func testDashboardIsAvailable() {
        XCTAssertTrue(DeckSection.allCases.contains { $0.rawValue == "Home" && !$0.isOptIn })
    }

    func testPaletteRanksPrefixAndHandlesUnorderedTerms() {
        XCTAssertEqual(CommandCenter.rank("Storage rules", query: "stor"), 0)
        XCTAssertEqual(CommandCenter.rank("Storage rules", query: "RULE sto"), 1)
        XCTAssertNil(CommandCenter.rank("Clear caches", query: "start"))
        XCTAssertEqual(CommandCenter.rank("Projects", query: "  "), 0)
    }

    func testProjectOwnershipUsesLongestPathAndExcludesSimilarNames() throws {
        let result = CommandCenter.loads("""
        1 24.5 512 /bin/node
        2 8.5 1024 /bin/claude
        3 12 400 /usr/local/bin/codex
        4 70 1234 node
        5 0 100 codex-helper
        bad row
        """, paths: [1:"/dev/app/web",2:"/dev/app",3:"/dev/app/sub/run",4:"/dev/apple",5:"/dev/app"],
        roots: ["/dev/app","/dev/app/sub"])
        XCTAssertEqual(result.count,2)
        let app = try XCTUnwrap(result.first { $0.id == "/dev/app" })
        XCTAssertEqual(app.cpu,33)
        XCTAssertEqual(app.memory,1636 * 1024)
        XCTAssertEqual(app.agents,["Claude"])
        XCTAssertEqual(result.last?.agents,["Codex"])
    }

    func testRecommendationsExcludeBusyAndSharedAndPrioritizeRecovery() {
        func row(_ path: String, _ deps: Dependencies, busy: Bool = false) -> WorktreeStatus {
            WorktreeStatus(repoPath: "/repo",defaultBranch:"main",currentBranch:"main",
                entry: WorktreeEntry(path:path,head:"abcd",branch:"topic"),
                merge:.merged(.contained),uncommitted:0,lastCommit:nil,inUse:busy,bytes:500,
                dependencies: deps)
        }
        let local = Dependencies.local(bytes: 200, identity: 42, fingerprint: "lock")
        let rows = [row("/shared",.shared), row("/busy",local,busy:true),row("/clean",.absent),row("/trim",local)]
        let caches = [ToolsService.CacheUsage(name:"Xcode DerivedData",path:"/build",bytes:1300),
                      ToolsService.CacheUsage(name:"npm",path:"/npm",bytes:100)]
        XCTAssertEqual(CommandCenter.hints(rows,caches:caches).map(\.id),["/trim","/npm","/build","/clean"])
        XCTAssertEqual(CommandCenter.breakdown(rows,caches:caches),[400,1600,1400])
    }
}
