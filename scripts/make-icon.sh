#!/bin/zsh
# Render the same vector artwork at each native resolution, including Retina.
set -euo pipefail
cd "$(dirname "$0")/.."
{
cat Sources/DevCommand/Brand.swift
cat <<'SWIFT'
func png(_ size: Int, template: Bool = false) -> Data {
    NSBitmapImageRep(cgImage: Brand.draw(size: size, template: template))
        .representation(using: .png, properties: [:])!
}
func write(_ file: String, _ data: Data) throws {
    try data.write(to: URL(fileURLWithPath: "assets/" + file), options: .atomic)
}
// Modern ICNS elements contain PNGs with a four-byte type and big-endian length.
func chunk(_ type: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
}
var icons = Data()
for (points, standard, retina) in [(16,"icp4","ic11"), (32,"icp5","ic12"),
    (128,"ic07","ic13"), (256,"ic08","ic14"), (512,"ic09","ic10")] {
    icons += chunk(standard, png(points))
    icons += chunk(retina, png(points * 2))
}
try write("AppIcon.icns", chunk("icns", icons))
try write("icon-1024.png", png(1024))
try write("Logo.png", png(128))
try write("MenuTemplate.png", png(18, template: true))
try write("MenuTemplate@2x.png", png(36, template: true))
SWIFT
} | swift -
