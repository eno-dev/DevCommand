import AppKit
import XCTest
@testable import DevCommand

final class BrandTests: XCTestCase {
    func testNeutralControlsInBothAppearances() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                guard let color = NSColor(Theme.accent).usingColorSpace(.sRGB) else { return XCTFail("Missing sRGB color") }
                XCTAssertLessThan(color.saturationComponent, 0.12)
                XCTAssertGreaterThan(abs(color.brightnessComponent - (name == .aqua ? 1 : 0)), 0.7)
            }
        }
    }

    func testGraphiteArtwork() throws {
        let rep = NSBitmapImageRep(cgImage: Brand.draw(size: 128, template: false))
        for y in [40, 89, 102] {
            let pixel = try XCTUnwrap(rep.colorAt(x: 64, y: y)?.usingColorSpace(.sRGB))
            XCTAssertLessThan(pixel.saturationComponent, 0.2)
            if y == 40 { XCTAssertGreaterThan(pixel.brightnessComponent, 0.8) }
        }
    }

    func testPressureUsesConfiguredThresholds() {
        let policy = StoragePolicy(low: 80, critical: 20, budget: 30)
        let gb: Int64 = 1_000_000_000
        XCTAssertEqual(policy.alert(free: 19*gb, used: 40*gb), .critical)
        XCTAssertEqual(policy.alert(free: 20*gb, used: 0), .low)
        XCTAssertEqual(policy.alert(free: 80*gb, used: 31*gb), .budget)
        XCTAssertNil(policy.alert(free: 80*gb, used: 30*gb))
        XCTAssertNil(policy.alert(free: nil, used: 0))
    }

    func testIconFamily() throws {
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets")
        let finder = try XCTUnwrap(NSImage(contentsOf: assets.appendingPathComponent("AppIcon.icns")))
        XCTAssertEqual(Set(finder.representations.map(\.pixelsWide)), [16,32,64,128,256,512,1024])
        XCTAssertTrue(Brand.menu.isTemplate)
        XCTAssertEqual(Brand.menu.size, NSSize(width: 18, height: 18))
        for (name, width) in [("Logo.png",128), ("icon-1024.png",1024), ("MenuTemplate.png", 18), ("MenuTemplate@2x.png",36)] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try Data(contentsOf: assets.appendingPathComponent(name))), name)
            XCTAssertEqual(bitmap.pixelsWide, width)
            XCTAssertEqual(bitmap.pixelsHigh, width)
            XCTAssertTrue(bitmap.hasAlpha)
            XCTAssertEqual(bitmap.colorAt(x: 0, y: 0)?.alphaComponent, 0)
            if name.hasPrefix("Menu") {
                let solid = (0..<width).flatMap { x in (0..<width).compactMap { y in bitmap.colorAt(x:x,y:y) } }
                    .filter { $0.alphaComponent > 0.8 }
                XCTAssertGreaterThan(solid.count, width * width / 5)
                XCTAssertTrue(solid.allSatisfy { $0.redComponent == 0 && $0.greenComponent == 0 && $0.blueComponent == 0 })
            }
        }
    }
}
