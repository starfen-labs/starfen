import CoreVideo
import Foundation
import IOSurface

/// What a screen is shown from: a few pictures that the window server reads from the memory they are written to, so that
/// none is copied on its way. While one is in sight the next is written, and only where the screen isn't what it was.
public struct Plates: Sendable {
    private struct Plate: Sendable {
        let picture: IOSurface
        /// Where the screen changed since this was written.
        var stale: RemoteScreen.Area
    }

    private var plates: [Plate] = []
    /// One in sight, the one before it, one on its way, and one to write to.
    public static let count = 4

    public init() {}

    /// Remembers what is different on the screen.
    public mutating func mark(_ changed: RemoteScreen.Area, of screen: RemoteScreen) {
        if let one = plates.first?.picture, one.width != screen.width || one.height != screen.height { plates = [] }
        for index in plates.indices { plates[index].stale = plates[index].stale.joined(with: changed) }
    }

    /// The screen as it is now, in a picture that nobody looks at. Nil while all of them are looked at.
    public mutating func next(of screen: RemoteScreen) -> IOSurface? {
        guard let index = plates.firstIndex(where: { !$0.picture.isInUse }) ?? another(for: screen) else { return nil }
        Plates.write(plates[index].stale, of: screen, into: plates[index].picture)
        plates[index].stale = RemoteScreen.Area(x: 0, y: 0, width: 0, height: 0)
        return plates[index].picture
    }

    /// Makes one more, if there aren't enough yet. Returns where it is.
    private mutating func another(for screen: RemoteScreen) -> Int? {
        let all = RemoteScreen.Area(x: 0, y: 0, width: screen.width, height: screen.height)
        guard plates.count < Plates.count, !all.isEmpty else { return nil }
        let properties: [IOSurfacePropertyKey: any Sendable] = [.width: all.width, .height: all.height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]
        guard let picture = IOSurface(properties: properties) else { return nil }
        // Without this its colors would be the display's own, and not the ones that were meant.
        picture.setAttachment(CGColorSpace.sRGB as String, forKey: kIOSurfaceColorSpace as String)
        plates.append(Plate(picture: picture, stale: all))
        return plates.count - 1
    }

    private static func write(_ area: RemoteScreen.Area, of screen: RemoteScreen, into picture: IOSurface) {
        let (right, bottom) = (min(area.x + area.width, screen.width), min(area.y + area.height, screen.height))
        guard area.x < right, area.y < bottom, picture.lock(options: [], seed: nil) == KERN_SUCCESS else { return }
        defer { picture.unlock(options: [], seed: nil) }
        screen.pixels.withUnsafeBytes { pixels in
            guard let from = pixels.baseAddress, pixels.count >= screen.width * screen.height * 4 else { return }
            for row in area.y..<bottom {
                memcpy(picture.baseAddress + row * picture.bytesPerRow + area.x * 4, from + (row * screen.width + area.x) * 4, (right - area.x) * 4)
            }
        }
    }
}
