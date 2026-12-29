import SwiftUI
import XCTest
@testable import DevCommand

final class SettingsSwitchTests: XCTestCase {
    @MainActor func testInactiveSwitchShowsStateInsideTrackInBothThemes() throws {
        _ = NSApplication.shared
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for size in [ControlSize.small, .regular] {
                for on in [false, true] {
                    let control = SettingsSwitch(title: "Home", isOn: .constant(on), showsTitle: false)
                        .controlSize(size).fixedSize().background(Color.gray)
                    let view = NSHostingView(rootView: control)
                    view.appearance = NSAppearance(named: appearance)
                    view.frame = NSRect(origin: .zero, size: view.fittingSize)
                    let window = NSWindow(contentRect: view.frame, styleMask: [.borderless],
                                          backing: .buffered, defer: false)
                    window.contentView = view
                    view.layoutSubtreeIfNeeded()
                    XCTAssertLessThanOrEqual(view.bounds.width, 56, "No freestanding state label")
                    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try assertTrack(bitmap, on: on)
                }
            }
        }
    }

    private func assertTrack(_ bitmap: NSBitmapImageRep, on: Bool) throws {
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        var blue = 0, whiteLeft = 0, whiteRight = 0
        for y in 0..<height {
            for x in 0..<width {
                let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                if pixel.blueComponent > pixel.redComponent + 0.25 { blue += 1 }
                if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) > 0.90 {
                    if x < width / 2 { whiteLeft += 1 } else { whiteRight += 1 }
                }
            }
        }
        let area = width * height
        if on {
            XCTAssertGreaterThan(blue, area / 5, "The blue fill should cover the track, even without focus")
            XCTAssertGreaterThan(whiteRight - whiteLeft, area / 12, "On puts the thumb on the right")
        } else {
            XCTAssertEqual(blue, 0, "Off uses a neutral track")
            XCTAssertGreaterThan(whiteLeft - whiteRight, area / 12, "Off puts the thumb on the left")
        }
    }
}
