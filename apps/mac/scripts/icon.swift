// Makes Resources/AppIcon.icns from the official art: the same picture, cut to the shape of a Mac icon.
// Run it with `swift scripts/icon.swift` from `apps/mac/`. The mark itself is not drawn here, only placed.
import AppKit

let art = "Resources/brand/starfen-white-bg-1024.png"
guard let image = NSImage(contentsOfFile: art), let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("\(art) is missing")
}
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Starfen-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func icon(_ pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.interpolationQuality = .high
    // Apple's grid for a Mac icon: a rounded square of 824 in a canvas of 1024, with a soft shadow under it.
    let plate = CGRect(x: size * 100 / 1024, y: size * 100 / 1024, width: size * 824 / 1024, height: size * 824 / 1024)
    let shape = CGPath(roundedRect: plate, cornerWidth: plate.width * 0.225, cornerHeight: plate.width * 0.225, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -size * 10 / 1024), blur: size * 20 / 1024, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(shape)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fillPath()
    context.restoreGState()
    context.addPath(shape)
    context.clip()
    context.draw(source, in: plate)
    let made = NSBitmapImageRep(cgImage: context.makeImage()!)
    return made.representation(using: .png, properties: [:])!
}

for (name, pixels) in [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128),
    ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024),
] {
    try icon(pixels).write(to: set.appendingPathComponent("\(name).png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
try? FileManager.default.removeItem(at: set)
print(tool.terminationStatus == 0 ? "made Resources/AppIcon.icns" : "iconutil failed")
