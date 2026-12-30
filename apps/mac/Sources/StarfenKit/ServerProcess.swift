import Foundation

/// A Starfen server that this app started, and stops again when it quits.
public final class ServerProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var output = ""

    /// Those that were started and not stopped yet, so that none is left behind when the app quits.
    private static let registry = NSLock()
    nonisolated(unsafe) private static var started: [ServerProcess] = []

    public static var hasRunning: Bool {
        registry.withLock { started.contains { $0.isRunning } }
    }

    /// Whether the app is quitting. From then on nothing is started anymore.
    nonisolated(unsafe) private static var isClosed = false

    /// Stops every server that this app started, also one that is only just starting.
    /// `forGood` is for the app that quits: one that would start a moment later would be left behind.
    public static func stopAll(patience: TimeInterval = 4, forGood: Bool = false) {
        let all = registry.withLock {
            if forGood { isClosed = true }
            return started
        }
        for server in all { server.stop(patience: patience) }
    }

    /// `home` is the server's own folder, and `port` the one it listens at. Without them the server takes its usual ones.
    public init(binary: String, home: String? = nil, port: Int? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["serve"] + (port.map { ["--port", "\($0)"] } ?? [])
        var environment = environment
        if let home { environment["STARFEN_HOME"] = home }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
    }

    /// All that it printed so far.
    public var printed: String {
        lock.lock()
        defer { lock.unlock() }
        return output
    }

    public var isRunning: Bool { process.isRunning }

    private func take(_ handle: FileHandle) {
        let data = handle.availableData
        guard !data.isEmpty else {
            handle.readabilityHandler = nil
            return
        }
        lock.lock()
        output += String(decoding: data, as: UTF8.self)
        // Only how it began is read, so what it says later isn't kept forever.
        if output.count > 16000 { output = String(output.suffix(8000)) }
        lock.unlock()
    }

    /// Opens the program once. If macOS asks the user whether its folder may be looked into, that lasts until they answered.
    private func untilReadable() async {
        guard let program = process.executableURL?.path else { return }
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let file = open(program, O_RDONLY)
                if file >= 0 { close(file) }
                done.resume()
            }
        }
    }

    /// Starts it, and waits until it says how it began. One that says nothing in time is stopped again.
    public func start(patience: TimeInterval = 30) async -> Setup.Began {
        // The user can be away while macOS asks them, so its time only begins after that.
        await untilReadable()
        if Task.isCancelled { return .failed("It was called off.") }
        let out = Pipe(), problems = Pipe()
        process.standardOutput = out
        process.standardError = problems
        out.fileHandleForReading.readabilityHandler = { [weak self] in self?.take($0) }
        problems.fileHandleForReading.readabilityHandler = { [weak self] in self?.take($0) }
        // Starting it and counting it among the started are one step, so that a quit in between can't miss it.
        var problem: Error?
        let ran = ServerProcess.registry.withLock { () -> Bool in
            guard !ServerProcess.isClosed else { return false }
            do {
                try process.run()
            } catch {
                problem = error
                return false
            }
            ServerProcess.started.append(self)
            return true
        }
        guard ran else {
            return .failed(problem.map { "It can’t be started: \($0.localizedDescription)" } ?? "It was called off.")
        }
        let began = Date()
        while Date().timeIntervalSince(began) < patience {
            // Nobody waits for it anymore, so it doesn't stay behind.
            if Task.isCancelled {
                stop()
                return .failed("It was called off.")
            }
            if let how = Setup.began(printed) {
                if case .running = how { return how }
                // What stopped by itself has nothing left to stop.
                stop()
                return how
            }
            if !process.isRunning {
                // What it printed last may still be on its way.
                try? await Task.sleep(for: .milliseconds(150))
                if let how = Setup.began(printed) { return how }
                let words = printed.split(whereSeparator: \.isNewline).last.map(String.init)
                return .failed(words ?? "It stopped at once, without a word.")
            }
            // It is there after some hundredths of a second, unless something keeps it.
            try? await Task.sleep(for: .milliseconds(Date().timeIntervalSince(began) < 2 ? 10 : 80))
        }
        stop()
        return .failed("It didn’t say that it runs.")
    }

    /// Asks it to stop, as Control-C in a terminal does, and makes it if it doesn't in time.
    /// It puts its agents away first, which takes a moment when many of them work.
    public func stop(patience: TimeInterval = 4) {
        defer { ServerProcess.registry.withLock { ServerProcess.started.removeAll { $0 === self } } }
        guard process.isRunning else { return }
        process.terminate()
        let asked = Date()
        while process.isRunning, Date().timeIntervalSince(asked) < patience { usleep(50000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}

/// How often a server that went away by itself is started again: a few times, and then it is the user's turn.
public struct Revival: Sendable {
    /// So many starts at most, within so many seconds.
    public var most: Int
    public var within: TimeInterval
    private var starts: [Date] = []

    public init(most: Int = 3, within: TimeInterval = 600) {
        self.most = most
        self.within = within
    }

    /// Whether one more start is fair now. If it is, it counts.
    public mutating func mayStart(at now: Date) -> Bool {
        starts.removeAll { now.timeIntervalSince($0) > within }
        guard starts.count < most else { return false }
        starts.append(now)
        return true
    }
}
