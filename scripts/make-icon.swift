// Draws Resources/AppIcon.icns: the Cornell insignia, in white, on Cornell red.
//   swift scripts/make-icon.swift   (from the project folder)
import AppKit

let source = NSImage(contentsOfFile: "Resources/cornell-insignia.png")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func context(_ size: Int) -> CGContext {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    return c
}

// The insignia is only 120 pixels wide: enlarged smoothly, then its soft edges sharpened
let big = 1200
let enlarged = context(big)
enlarged.draw(source, in: CGRect(x: 0, y: 0, width: big, height: big))
let pixels = enlarged.data!.assumingMemoryBound(to: UInt8.self)
for i in 0..<(big * big) {
    let alpha = Double(pixels[i * 4 + 3]) / 255
    let sharp = UInt8(255 * min(1, max(0, (alpha - 0.5) * 7 + 0.5)))
    for channel in 0..<4 { pixels[i * 4 + channel] = sharp }
}
let insignia = enlarged.makeImage()!

let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale, s = CGFloat(size) / 1024
        let c = context(size)
        let plate = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s) // macOS icon grid
        c.addPath(CGPath(roundedRect: plate, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil))
        c.clip()
        let colors = [CGColor(srgbRed: 0.78, green: 0.14, blue: 0.14, alpha: 1), CGColor(srgbRed: 0.60, green: 0.08, blue: 0.08, alpha: 1)]
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
                             start: CGPoint(x: 0, y: plate.maxY), end: CGPoint(x: 0, y: plate.minY), options: [])
        c.draw(insignia, in: plate.insetBy(dx: 130 * s, dy: 130 * s))
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: set.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
