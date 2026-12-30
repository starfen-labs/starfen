import Observation

/// A part of something that is shown. Who looks at it can be told when it changes, and hears nothing of the
/// parts beside it. To change it tells nobody yet: whoever holds all of it does that, once it is in place.
@propertyWrapper public struct Watched<Value: Equatable & Sendable>: Equatable, Sendable {
    private var value: Value
    /// Knows who looks. A copy has the same one.
    private let signal = Signal()
    /// Whether a value is news, given the one before it.
    private let isNews: @Sendable (Value, Value) -> Bool

    public init(wrappedValue: Value, isNews: @escaping @Sendable (Value, Value) -> Bool = { $0 != $1 }) {
        value = wrappedValue
        self.isNews = isNews
    }

    public var wrappedValue: Value {
        get {
            signal.looked()
            return value
        }
        set { value = newValue }
    }

    /// The value for whoever doesn't want to be told of its changes.
    var unwatched: Value { value }

    /// Tells those who look, if it isn't what it was before. True if that was news.
    @discardableResult
    func tell(since before: Watched) -> Bool {
        guard isNews(before.value, value) else { return false }
        signal.changed()
        return true
    }

    public static func == (one: Watched, other: Watched) -> Bool { one.value == other.value }
}

/// Tells whoever looked at something that it changed. Who looks is no part of what the thing is, so any two are alike.
final class Signal: Observable, Sendable, Equatable {
    private let registrar = ObservationRegistrar()
    private var it: Bool { true }

    func looked() { registrar.access(self, keyPath: \.it) }
    func changed() { registrar.withMutation(of: self, keyPath: \.it) {} }

    static func == (one: Signal, other: Signal) -> Bool { true }
}
