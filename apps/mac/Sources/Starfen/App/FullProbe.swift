#if DEMO
import AppKit

/// The window in full screen, for real. That takes the whole screen, so it is done only while nobody is at the Mac.
extension Probe {
    private static var wasAlone = false

    static func fill(_ window: NSWindow?, _ fills: Bool) async {
        guard let window, let any = CGEventType(rawValue: ~0) else { return }
        guard !fills || wasAlone || CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any) > 40 else {
            print("full: somebody is at the Mac")
            NSApp.terminate(nil)
            return
        }
        // From here on, whoever moves the pointer for this run watches for the user.
        wasAlone = true
        if fills {
            window.level = .normal
            window.collectionBehavior = [.fullScreenPrimary]
            NSApp.setActivationPolicy(.accessory)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        if window.styleMask.contains(.fullScreen) != fills { window.toggleFullScreen(nil) }
        try? await Task.sleep(for: .milliseconds(1600))
        print("full: \(window.styleMask.contains(.fullScreen)) · seen \(window.isVisible) · window \(window.frame) of \(window.screen?.frame ?? .zero)")
    }

    /// Which window a click at a place goes to: one of the app's own, or another's.
    private static func under(_ point: NSPoint) -> String {
        var (number, others) = (0, 0)
        while others < 6 {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
            if let own = NSApp.windows.first(where: { $0.windowNumber == number }) { return "\(type(of: own)), under \(others) of others" }
            others += 1
        }
        return "none of these"
    }

    /// Tells each change of the lights for so many milliseconds: the window's own, and the system's strip.
    static func watchLights(_ model: AppModel, in window: NSWindow?, for milliseconds: Int) async {
        let began = Date()
        var last = ""
        repeat {
            let bar = window?.standardWindowButton(.closeButton)?.superview?.superview
            let strip = bar?.window === window ? "in the window" : "in a strip that shows \(bar?.window?.alphaValue ?? -1) and takes clicks \(!(bar?.window?.ignoresMouseEvents ?? true))"
            let below = (window?.screen?.frame.maxY ?? 0) - NSEvent.mouseLocation.y
            let now = "\(window?.isVisible == true ? "" : "closed · ")out \(model.lightsAreOut) · the system's hidden \(bar?.isHidden ?? false), \(strip) · covered \(model.menuBarOver) · Island \(model.isIslandHovered) · active \(NSApp.isActive) · a click goes to \(under(NSEvent.mouseLocation))"
            if now != last { print("lights \(Int(Date().timeIntervalSince(began) * 1000)) ms: \(now) · pointer \(Int(NSEvent.mouseLocation.x)),\(Int(below)) from the top") }
            last = now
            try? await Task.sleep(for: .milliseconds(8))
        } while Date().timeIntervalSince(began) * 1000 < Double(milliseconds)
    }
}
#endif
