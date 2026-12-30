import StarfenKit

/// How things were when the app was last open. It is read while the app itself still begins, so that the window finds it ready.
enum Recalled {
    private static let reading: Task<Recollection?, Never>? = {
        let launch = Launch.current
        guard !launch.demo, launch.shots == nil, launch.join == nil, !launch.setup, launch.client == nil else { return nil }
        let kept = launch.kept
        return Task.detached(priority: .userInitiated) { kept.past }
    }()

    static func begin() { _ = reading }

    static var past: Recollection? { get async { await reading?.value } }
}
