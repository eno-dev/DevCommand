import XCTest
import SwiftUI
@testable import DevCommand

final class PanelRenderTests: XCTestCase {
    @MainActor func testStoragePanelRenders() throws {
        _ = NSApplication.shared
        try render(RootView(initial: .storage), "storage")
    }

    @MainActor func testDashboardAndPaletteRender() throws {
        _ = NSApplication.shared
        let model = ActivityMonitor()
        model.updated = Date()
        model.loads = [.init(id: "/dev/Workspace", cpu: 12.4, memory: 241_000_000, agents: ["Claude"], count: 3),
                       .init(id: "/dev/Mobile", cpu: 7.1, memory: 125_000_000, agents: ["Codex"], count: 1)]
        try render(HomeView(activity: model) { _ in }.frame(width: 506, height: 470), "home")
        try render(CommandPalette(sections: DeckSection.allCases, go: { _,_ in }, preferences: {}, close: {})
            .frame(width: 506,height: 510), "palette")
        try render(SettingsView(), "settings", width: 635, height: 510)
        let caches = [ToolsService.CacheUsage(name:"npm",path:"/test/npm",bytes:800_000_000)]
        let item = WorktreeStatus(repoPath:"/demo/Workspace",defaultBranch:"main",currentBranch:"main",
                                  entry:.init(path:"/demo/Worktree",head:"abc",branch:"feat"),
                                  merge:.merged(.contained),uncommitted:0,lastCommit:nil,inUse:false,
                                  bytes:2_000_000_000,dependencies:.local(bytes:1_300_000_000,identity:1,fingerprint:"x"))
        try render(VStack(alignment: .leading,spacing: 12) {
            StorageSummary(rows: [item], caches: caches, growth: 272_000_000, skipped: 0, duplicates: 0)
            StorageBreakdown(rows:[item],caches:caches) { _ in }
        }.padding(16).frame(width:506,height:460), "review",height:460)
        try render(StorageReview(installs: [item], caches: [], busy: false, cancel: {}, approve: {}),
                   "preview", width: 458, height: 410)
    }

    @MainActor private func render<V:View>(_ content: V, _ name: String, width: CGFloat = 506, height: CGFloat = 622) throws {
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            let view = NSHostingView(rootView: content.frame(width:width,height:height,alignment:.top)
                .background(Color(nsColor: .windowBackgroundColor)).tint(Theme.accent))
            view.appearance = NSAppearance(named: theme)
            view.frame = NSRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            if name == "settings" {
                // Native List rows can be omitted by offscreen bitmap capture.
                func findTable(_ parent: NSView) -> NSTableView? {
                    if let table = parent as? NSTableView { return table }
                    for child in parent.subviews {
                        if let table = findTable(child) { return table }
                    }
                    return nil
                }
                let table = try XCTUnwrap(findTable(view))
                XCTAssertGreaterThanOrEqual(table.numberOfRows, DeckSection.allCases.count)
                XCTAssertGreaterThan(table.visibleRect.height, 0)
            }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5000)
            if let dir = ProcessInfo.processInfo.environment["DEVCOMMAND_SNAPSHOTS"] {
                try png.write(to: URL(fileURLWithPath: dir + "/" + name + "-" + theme.rawValue + ".png"))
            }
        }
    }
}
