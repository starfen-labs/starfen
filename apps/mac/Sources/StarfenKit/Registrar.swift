import Observation

/// Lets an `@Observable` class tell its views once a change is made. What comes with `@Observable` tells them before that:
/// SwiftUI sometimes looks again right then, sees how it was, and never hears what it became.
public struct Registrar: Sendable {
    private let registrar = ObservationRegistrar()

    public init() {}

    public func access<Subject: Observable, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {
        registrar.access(subject, keyPath: keyPath)
    }

    public func willSet<Subject: Observable, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {}

    public func didSet<Subject: Observable, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {
        registrar.withMutation(of: subject, keyPath: keyPath) {}
    }

    public func withMutation<Subject: Observable, Member, Result>(
        of subject: Subject, keyPath: KeyPath<Subject, Member>, _ mutation: () throws -> Result
    ) rethrows -> Result {
        defer { didSet(subject, keyPath: keyPath) }
        return try mutation()
    }
}
