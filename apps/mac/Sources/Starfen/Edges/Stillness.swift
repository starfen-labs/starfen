import AppKit

/// Sees from the start of the app on whether somebody is at the Mac, and lets the sky rest for as long as nobody is.
@MainActor final class Stillness {
    static let shared = Stillness()
    /// After this long without a key or a move the sky comes to rest.
    private static let still: TimeInterval = 120
    private var timer: Timer?
    /// What waits for the first key or move after that.
    private var waits: [Any] = []
    /// Hears now and then how long nobody has touched the Mac.
    var tell: ((TimeInterval) -> Void)?

    func start() {
        guard timer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = 10
        self.timer = timer
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SkyRest.savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }

    private func look() {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle >= Self.still { rest() }
        tell?(idle)
    }

    private func rest() {
        guard waits.isEmpty else { return }
        SkyRest.isAlone = true
        waits = Pointer.watch { [weak self] in self?.stir() }
        let kinds: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .scrollWheel, .leftMouseDown, .rightMouseDown]
        let own = NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self] event in
            MainActor.assumeIsolated { self?.stir() }
            return event
        }
        if let own { waits.append(own) }
    }

    private func stir() {
        waits.forEach(NSEvent.removeMonitor)
        waits = []
        SkyRest.isAlone = false
    }
}
