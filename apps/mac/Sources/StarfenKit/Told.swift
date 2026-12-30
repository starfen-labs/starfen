import Observation

/// What others are told of once it is so. Some of them look again at once, while they are told: what `@Observable` tells
/// is still as it was then, and whoever saw that would never hear what it became.
@propertyWrapper public final class Told<Value: Equatable>: Observable {
    private let registrar = ObservationRegistrar()
    /// How it is, for whoever doesn't want to be told when that changes.
    public private(set) var projectedValue: Value

    public init(wrappedValue: Value) { projectedValue = wrappedValue }

    public var wrappedValue: Value {
        get {
            registrar.access(self, keyPath: \.wrappedValue)
            return projectedValue
        }
        set {
            guard newValue != projectedValue else { return }
            projectedValue = newValue
            registrar.withMutation(of: self, keyPath: \.wrappedValue) {}
        }
    }
}
