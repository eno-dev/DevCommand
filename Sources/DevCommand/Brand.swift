import AppKit

/// The same paths supply the status item, header and Finder artwork.
enum Brand {
    static let menu = image(template: true)
    static let logo = image(template: false)

    private static func image(template: Bool) -> NSImage {
        let name = template ? "MenuTemplate" : "Logo"
        let image = Bundle.main.url(forResource: name, withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) } ?? NSImage(cgImage: draw(size: template ? 36 : 128, template: template), size: .zero)
        image.isTemplate = template
        if template { image.size = NSSize(width: 18, height: 18) }
        return image
    }

    static func draw(size: Int, template: Bool) -> CGImage {
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let unit = CGFloat(size) / 18
        c.scaleBy(x: unit, y: unit)
        func ink(_ value: Int) -> CGColor {
            CGColor(red: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        func plate(_ rect: CGRect, _ radius: CGFloat, _ start: Int, _ end: Int) {
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            c.addPath(path)
            if template {
                c.setFillColor(ink(0))
                c.fillPath()
                return
            }
            c.saveGState()
            c.clip()
            let gradient = CGGradient(colorsSpace: rgb, colors: [ink(start), ink(end)] as CFArray, locations: nil)!
            c.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.maxY),
                                 end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
            c.restoreGState()
        }
        if !template {
            plate(CGRect(x: 0.5, y: 0.5, width: 17, height: 17), 4.15, 0x62636A, 0x121215)
            plate(CGRect(x: 0.62, y: 0.62, width: 16.76, height: 16.76), 4.03, 0x34363B, 0x101114)
            c.translateBy(x: 2.7, y: 2.7)
            c.scaleBy(x: 0.7, y: 0.7)
        }
        plate(CGRect(x: 4, y: 1, width: 10, height: 1.55), 0.775, 0x727985, 0x606772)
        plate(CGRect(x: 2.5, y: 3.5, width: 13, height: 1.55), 0.775, 0xB1B7C0, 0x979EA9)
        plate(CGRect(x: 0.5, y: 6, width: 17, height: 11), 2.8, 0xFAFAFA, 0xD8DCE3)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setLineWidth(template ? 1.65 : 1.85)
        c.setStrokeColor(ink(0x17191D))
        if template { c.setBlendMode(.clear) }
        c.move(to: CGPoint(x: 4.7, y: 14))
        c.addLine(to: CGPoint(x: 7.5, y: 11.5))
        c.addLine(to: CGPoint(x: 4.7, y: 9))
        c.move(to: CGPoint(x: 9.7, y: 9))
        c.addLine(to: CGPoint(x: 13.4, y: 9))
        c.strokePath()
        return c.makeImage()!
    }
}
