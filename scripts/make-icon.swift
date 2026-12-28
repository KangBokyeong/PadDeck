// Draws Resources/AppIcon.icns. Run from the project folder, only when the design changes:
//   swift scripts/make-icon.swift
// The tile is the trackpad: one drawn L ending in a fingertip. 1024 grid, origin bottom left.
import SwiftUI

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 } + [1])!
}
let mint = color(0x7CC8A8), white = color(0xFFFFFF), finger = color(0x25332E)

func render(_ px: Int) -> CGImage {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // At 16 and 32 px the tile grows slightly so its edges sit on whole pixels.
    let grow: CGFloat = px == 16 ? 896.0 / 824 : px == 32 ? 832.0 / 824 : 1
    c.saveGState()
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    c.translateBy(x: 512, y: 512); c.scaleBy(x: grow, y: grow); c.translateBy(x: -512, y: -512)
    c.addPath(RoundedRectangle(cornerRadius: 186, style: .continuous)
        .path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath)
    c.setFillColor(mint); c.fillPath()
    if px > 16 {
        c.move(to: CGPoint(x: 346, y: 718))
        c.addArc(tangent1End: CGPoint(x: 346, y: 346), tangent2End: CGPoint(x: 662, y: 346), radius: 150)
        c.addLine(to: CGPoint(x: 662, y: 346))
        c.setLineWidth(116); c.setLineCap(.round); c.setStrokeColor(white); c.strokePath()
        c.setFillColor(finger); c.fillEllipse(in: CGRect(x: 550, y: 234, width: 224, height: 224))
    }
    c.restoreGState()
    if px == 16 {
        c.setFillColor(white); c.fill([CGRect(x: 4, y: 4, width: 3, height: 8), CGRect(x: 4, y: 4, width: 5, height: 3)])
        c.setFillColor(finger); c.fill(CGRect(x: 9, y: 4, width: 3, height: 3))
    }
    return c.makeImage()!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("PadDeck-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: set) }
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try NSBitmapImageRep(cgImage: render(size * scale)).representation(using: .png, properties: [:])!
            .write(to: set.appendingPathComponent(name))
    }
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                           arguments: ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"])
tool.waitUntilExit()
print(tool.terminationStatus == 0 ? "Resources/AppIcon.icns" : "iconutil failed (\(tool.terminationStatus))")
