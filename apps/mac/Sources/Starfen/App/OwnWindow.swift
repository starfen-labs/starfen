import AppKit

/// Pictures of the app's own windows, as the screen has them. Only its own: that needs no permission, and shows nothing else.
enum OwnWindow {
    private typealias Take = @Sendable @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    /// The SDK no longer offers this call, so it is looked up. On a Mac that has none there is no picture, and nothing breaks.
    nonisolated private static let take: Take? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Take.self) }

    /// 9 is "at the screen's own sharpness, without the frame around it", and 17 the same at one dot for each point.
    nonisolated static func picture(_ number: UInt32, part: CGRect = .null, options: UInt32 = 9) -> CGImage? {
        // 8 is "only this window".
        take?(part, 8, number, options)?.takeRetainedValue()
    }

    static func picture(of window: NSWindow) -> CGImage? {
        UInt32(exactly: window.windowNumber).flatMap { picture($0) }
    }
}
