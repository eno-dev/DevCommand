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

    @MainActor func testSettingsPagesRender() throws {
        _ = NSApplication.shared
        let size = SettingsView.size
        let settings = SettingsStore(layoutDefaults: try settingsDefaults())
        settings.toggleSection(.sims, false)
        settings.toggleSection(.worktrees, true)
        settings.toggleTool(.timestamp, false)
        settings.moveTools(from: [2], to: 1)
        try render(SettingsView(settings: settings), "settings", width: size.width, height: size.height,
                   expectedRows: DeckSection.allCases.count,
                   enabledRows: settings.orderedSections().map(settings.sectionEnabled))
        for page in SettingsPage.allCases where page != .panels {
            try render(SettingsView(initial: page, settings: settings), "settings-" + page.rawValue.lowercased(),
                       width: size.width, height: size.height,
                       expectedRows: page == .tools ? DevTool.allCases.count : nil,
                       enabledRows: page == .tools ? settings.orderedTools().prefix(6).map(settings.toolEnabled) : [])
        }
        settings.toggleSection(.sims, true)
        settings.moveSections(from: [7], to: 1)
        try render(SettingsView(settings: settings), "settings-reordered", width: size.width, height: size.height,
                   expectedRows: DeckSection.allCases.count, enabledRows: settings.orderedSections().map(settings.sectionEnabled))
        settings.density = .compact
        settings.filters.remember = true
        settings.openingPanel = .storage
        try render(SettingsView(settings: settings), "settings-compact", width: size.width, height: size.height,
                   expectedRows: DeckSection.allCases.count, enabledRows: settings.orderedSections().map(settings.sectionEnabled))
        try render(SettingsView(initial: .menuBar, settings: settings), "settings-menu-compact",
                   width: size.width, height: size.height)
        try render(SettingsView(settings: settings, query: "default"), "settings-search",
                   width: size.width, height: size.height)
    }

    @MainActor private func render<V:View>(_ content: V, _ name: String, width: CGFloat = 506, height: CGFloat = 622,
                                           expectedRows: Int? = nil, enabledRows: [Bool] = []) throws {
        for theme in [NSAppearance.Name.aqua, .darkAqua] {
            let view = NSHostingView(rootView: content.frame(width:width,height:height,alignment:.top)
                .background(Color(nsColor: .windowBackgroundColor)).tint(Theme.accent))
            view.appearance = NSAppearance(named: theme)
            view.frame = NSRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            // Realize the rows without activating the window. Native switches lose their tint here.
            if !enabledRows.isEmpty || (name.hasPrefix("settings") && ProcessInfo.processInfo.environment["DEVCOMMAND_SNAPSHOTS"] != nil) {
                window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
                window.orderBack(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            }
            defer { window.orderOut(nil) }
            view.layoutSubtreeIfNeeded()
            var switchRects: [NSRect] = []
            if let expectedRows {
                func findTable(_ parent: NSView) -> NSTableView? {
                    if let table = parent as? NSTableView { return table }
                    for child in parent.subviews {
                        if let table = findTable(child) { return table }
                    }
                    return nil
                }
                let table = try XCTUnwrap(findTable(view))
                XCTAssertEqual(table.numberOfRows, expectedRows, "Keep instructions outside the reorderable rows")
                switchRects = enabledRows.indices.map { index in
                    let row = table.convert(table.rect(ofRow: index), to: view)
                    return NSRect(x: row.maxX - 100, y: row.midY - 10, width: 100, height: 20)
                }
                XCTAssertGreaterThan(table.visibleRect.height, 0)
                if name.hasPrefix("settings"), expectedRows == DeckSection.allCases.count, table.numberOfRows > 1 {
                    XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: table.numberOfRows - 1)),
                                  "Every panel should fit without scrolling")
                    XCTAssertGreaterThanOrEqual(table.rect(ofRow: 1).height, 44,
                                                "Allow room for the panel name and its explanation")
                    if name == "settings-compact" {
                        XCTAssertLessThan(table.rect(ofRow: 1).height, 54)
                    }
                }
            }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            for (index, rect) in switchRects.enumerated() {
                let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
                let top = view.isFlipped ? rect.minY : view.bounds.height - rect.maxY
                let hasBlue = (Int(top * scale)..<Int((top + rect.height) * scale)).contains { y in
                    (Int(rect.minX * scale)..<Int(rect.maxX * scale)).contains { x in
                        guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                        return pixel.blueComponent > pixel.redComponent + 0.2
                    }
                }
                XCTAssertEqual(hasBlue, enabledRows[index], "Row \(index) must signal its state while inactive in \(theme.rawValue)")
            }
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 5000)
            if let dir = ProcessInfo.processInfo.environment["DEVCOMMAND_SNAPSHOTS"] {
                try png.write(to: URL(fileURLWithPath: dir + "/" + name + "-" + theme.rawValue + ".png"))
            }
        }
    }
}
