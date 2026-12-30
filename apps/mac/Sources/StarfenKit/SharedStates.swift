import Foundation

/// What an app shares with the user's other devices by way of the server, such as how the Personal Agent looks.
/// The server remembers each thing by its name, whatever is in it. What it has counts, until something is changed here.
@MainActor public final class SharedStates {
    /// How long to wait between two looks, and how long after a server said that it remembers no such things.
    static let pause: TimeInterval = 4
    static let longPause: TimeInterval = 300

    private let client: StarfenClient
    private let names: () -> [String]
    private let value: (_ name: String) -> JSON?
    private let take: (_ value: JSON, _ name: String) -> Void
    /// Which version of each was read here, or written.
    private var known: [String: Int] = [:]
    /// What was changed here, until the server has it.
    private var due: [String: JSON] = [:]
    private var next = Date.distantPast

    /// `value` gives what this device has under a name, and `take` is told what another device left under one. Null is nothing.
    public init(client: StarfenClient, names: @escaping @autoclosure () -> [String], value: @escaping (String) -> JSON?, take: @escaping (JSON, String) -> Void) {
        self.client = client
        self.names = names
        self.value = value
        self.take = take
    }

    /// Something was changed here, and the others are to have it. If the server is away, it gets that with a later look.
    public func change(_ name: String, to value: JSON) async {
        due[name] = value
        await send(name)
    }

    private func send(_ name: String) async {
        guard let value = due[name], let made = try? await client.setState(name, value) else { return }
        known[name] = made["version"].int
        if due[name] == value { due[name] = nil }
    }

    /// Looks at what the others left there, if it's time to.
    public func look(now: Date = Date()) async {
        guard now >= next else { return }
        next = now.addingTimeInterval(SharedStates.pause)
        for name in due.keys { await send(name) }
        let there: [String: Int]
        do {
            there = try await client.states()
        } catch WireError.refused(let status, _, _) where status == 404 || status == 403 {
            next = now.addingTimeInterval(SharedStates.longPause)
            return
        } catch { return }
        for name in names() where due[name] == nil {
            if let version = there[name] {
                guard version != known[name], let state = try? await client.state(name), due[name] == nil else { continue }
                known[name] = state["version"].int
                take(state["value"], name)
            } else if known.removeValue(forKey: name) != nil {
                // Another device had the server forget it.
                take(.null, name)
            } else if let own = value(name), let made = try? await client.setState(name, own, version: 0) {
                // It is from before the server knew of it, so the others get it now.
                known[name] = made["version"].int
            }
        }
    }
}
