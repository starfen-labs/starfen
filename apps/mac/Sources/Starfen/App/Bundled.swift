import Foundation

/// What the app brings along: inside its bundle, or in the repository while it is developed and runs without one.
nonisolated enum Bundled {
    #if DEBUG
    private static let repository: URL? = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources")
    #else
    /// An app that goes out has its bundle, and doesn't tell where its sources were on the Mac that built it.
    private static let repository: URL? = nil
    #endif

    /// In the bundle, what comes from `folder` lies at the top.
    static func file(_ path: String, from folder: String? = nil) -> URL? {
        let kept = repository.map { repository in folder.map(repository.appendingPathComponent) ?? repository }
        return [Bundle.main.resourceURL, kept].compactMap { $0?.appendingPathComponent(path) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func data(_ path: String, from folder: String? = nil) -> Data? { file(path, from: folder).flatMap { try? Data(contentsOf: $0) } }
}
