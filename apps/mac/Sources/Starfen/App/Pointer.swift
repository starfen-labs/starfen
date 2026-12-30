import AppKit

/// Tells of every move of the pointer: over the app's own windows, and over everything else.
enum Pointer {
    static func watch(_ moved: @escaping () -> Void) -> [Any] {
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        let others = NSEvent.addGlobalMonitorForEvents(matching: kinds) { _ in MainActor.assumeIsolated { moved() } }
        let own = NSEvent.addLocalMonitorForEvents(matching: kinds) { event in
            MainActor.assumeIsolated { moved() }
            return event
        }
        return [others, own].compactMap { $0 }
    }
}
