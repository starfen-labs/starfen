import AppKit
import Darwin

/// The app that a process on this Mac runs in, such as the terminal that a command was typed in.
enum HostApp {
    /// Nil if none of those it came from has a window, as with one that a server on this Mac began.
    static func of(_ process: Int) -> NSRunningApplication? {
        guard var next = pid_t(exactly: process) else { return nil }
        for _ in 0..<16 {
            guard let parent = parent(of: next), parent > 1 else { return nil }
            if let app = NSRunningApplication(processIdentifier: parent), app.activationPolicy == .regular { return app }
            next = parent
        }
        return nil
    }

    private static func parent(of process: pid_t) -> pid_t? {
        var about = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, process]
        guard sysctl(&name, u_int(name.count), &about, &size, nil, 0) == 0, size > 0 else { return nil }
        return about.kp_eproc.e_ppid
    }
}

extension AppModel {
    /// The app on this Mac in which a piece of work runs, if it is one that Starfen only looks at.
    func host(of work: String) -> NSRunningApplication? {
        guard reach == nil, !isMadeUp, let there = world.work(work)?.elsewhere, !there.isOver, let process = there.process else { return nil }
        return HostApp.of(process)
    }
}

extension NSRunningApplication {
    /// Brings its windows to the front. The app that is there has to let go of that place first.
    func comeForward() {
        NSApp.yieldActivation(to: self)
        activate(from: .current)
    }
}
