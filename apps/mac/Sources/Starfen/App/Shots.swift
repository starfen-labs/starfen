import AppKit
import StarfenKit
import SwiftUI

// The app takes pictures of its own windows, so a change can be checked against the design.

enum Shots {
    /// The level of a window that is there to have its picture taken, and that nobody is to see.
    static let under = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(Launch.current.over ? .screenSaverWindow : .desktopWindow)) - 1)

    /// Pictures of the windows that the running app shows right now, each as the screen has it.
    static func selfie(into folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for (index, window) in NSApp.windows.enumerated() where window.isVisible {
            // The menu bar's own window has a number that the window server can't be asked by.
            guard let number = UInt32(exactly: window.windowNumber) else { continue }
            let name = window.title.isEmpty ? String(describing: type(of: window)) : window.title
            let file = URL(fileURLWithPath: folder).appendingPathComponent("window-\(index)-\(name).png")
            guard let image = OwnWindow.picture(number),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                print("FAILED \(name)")
                continue
            }
            try? data.write(to: file)
            print("selfie \(file.lastPathComponent) \(Int(window.frame.width))x\(Int(window.frame.height)) level \(window.level.rawValue) seen \(window.occlusionState.contains(.visible)) active \(NSApp.isActive)")
        }
    }

    /// Since when a film goes on, if one does.
    private(set) static var filming: Date?
    /// How far that film is, in thousandths of a second, as its pictures are named.
    static var filmedFor: Int? { filming.map { Int(Date().timeIntervalSince($0) * 1000) } }

    /// Films one of the app's own windows for a while, at its plain size. Each picture is named by the
    /// thousandth of a second it was taken at, so that what moves can be looked at moment after moment.
    static func film(window number: UInt32, into folder: String, seconds: Double, every: Double, part: CGRect = .null, onGray: Bool = false) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let began = Date()
        filming = began
        Thread.detachNewThread {
            var taken = 0
            while Date().timeIntervalSince(began) < seconds {
                let at = Date()
                if let image = OwnWindow.picture(number, part: part, options: 17),
                   let data = NSBitmapImageRep(cgImage: onGray ? laidOnGray(image) : image).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
                    let name = String(format: "f-%06d.jpg", Int(at.timeIntervalSince(began) * 1000))
                    try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                    taken += 1
                }
                let left = every - Date().timeIntervalSince(at)
                if left > 0 { Thread.sleep(forTimeInterval: left) }
            }
            print("filmed \(taken) pictures in \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
        }
    }

    /// What is seen through is gray then, so that white words are seen there too.
    nonisolated private static func laidOnGray(_ image: CGImage) -> CGImage {
        let room = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(room)
        context.draw(image, in: room)
        return context.makeImage() ?? image
    }
}
