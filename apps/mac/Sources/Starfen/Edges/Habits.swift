import AppKit
import ServiceManagement

/// What the Mac itself does for Starfen: it opens the app at login, and stays awake while agents work.
@MainActor final class Habits {
    private var activity: NSObjectProtocol?

    /// Whether the app opens when the user logs in, as the system has it.
    var startsAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    /// Whether the Mac is to stay awake while agents work. The user's choice is kept.
    var staysAwake: Bool {
        get { UserDefaults.standard.object(forKey: "staysAwake") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "staysAwake") }
    }

    /// Asks the system to open the app at login, or not to anymore. Gives back why it couldn't.
    func setStartsAtLogin(_ isOn: Bool) -> String? {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return "macOS didn’t take that: \(error.localizedDescription)"
        }
    }

    /// Keeps the Mac from falling asleep, or lets it again. The screen may still go dark.
    func keepAwake(_ isOn: Bool) {
        if isOn, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled], reason: "Agents are working")
        } else if !isOn, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }

    var isKeepingAwake: Bool { activity != nil }
}
