import Foundation
import Synchronization

/// An event of a response's stream, as it is read.
public struct StreamEvent: Sendable, Equatable {
    public var name: String
    public var data: JSON

    public init(name: String, data: JSON) {
        self.name = name
        self.data = data
    }

    /// Nil if what came with it can't be read.
    public init?(_ event: ServerEvent) {
        guard let data = try? JSON(text: event.data) else { return nil }
        self.init(name: event.name, data: data)
    }

    /// Takes on what comes right after this one, if both are pieces of the same text.
    mutating func join(_ next: StreamEvent) -> Bool {
        guard name == next.name, name == "response.output_text.delta" || name == "response.reasoning_summary_text.delta",
              data["item_id"] == next.data["item_id"], case .object(var fields) = data else { return false }
        fields["delta"] = .string(data["delta"].text + next.data["delta"].text)
        data = .object(fields)
        return true
    }
}

/// What a stream brings. It is read as it comes, away from the main thread, and lies here until someone takes all of it
/// at once: a screen that changes for each word an agent writes does little else.
public final class EventTray: Sendable {
    private struct Kept {
        var events: [StreamEvent] = []
        /// How the stream ended, once it did.
        var end: Result<Void, any Error>?
        var waits: CheckedContinuation<Void, Never>?
    }

    private let kept = Mutex(Kept())
    private let reads = Mutex<Task<Void, Never>?>(nil)

    public init(_ stream: AsyncThrowingStream<ServerEvent, any Error>) {
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                for try await event in stream {
                    guard let event = StreamEvent(event) else { continue }
                    self?.take { kept in
                        if kept.events.isEmpty || !kept.events[kept.events.count - 1].join(event) { kept.events.append(event) }
                    }
                }
                self?.take { $0.end = .success(()) }
            } catch {
                self?.take { $0.end = .failure(error) }
            }
        }
        reads.withLock { $0 = task }
    }

    deinit { reads.withLock { $0?.cancel() } }

    /// All that came since the last time, as soon as there is something. Nil once the stream is over; what broke it off is thrown.
    public func next() async throws -> [StreamEvent]? {
        while true {
            try Task.checkCancellation()
            let (events, end) = kept.withLock { kept in
                defer { kept.events = [] }
                return (kept.events, kept.end)
            }
            if !events.isEmpty { return events }
            if let end {
                try end.get()
                return nil
            }
            await withTaskCancellationHandler {
                await withCheckedContinuation { waits in
                    let isThere = kept.withLock { kept in
                        guard kept.events.isEmpty, kept.end == nil, !Task.isCancelled else { return true }
                        kept.waits = waits
                        return false
                    }
                    if isThere { waits.resume() }
                }
            } onCancel: {
                take { _ in }
            }
        }
    }

    /// Changes what lies here, and tells whoever waits for that.
    private func take(_ change: (inout Kept) -> Void) {
        let waits = kept.withLock { kept in
            change(&kept)
            defer { kept.waits = nil }
            return kept.waits
        }
        waits?.resume()
    }
}
