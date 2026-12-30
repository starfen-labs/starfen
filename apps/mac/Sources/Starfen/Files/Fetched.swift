import Foundation

/// Files of another computer that were brought to this Mac to look at. They are gone when the app quits.
@MainActor final class Fetched {
    static let shared = Fetched()
    private var folder = Fetched.fresh()

    private static func fresh() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Starfen-looks-\(UUID().uuidString)")
    }

    /// Writes a file down under its own name, in a folder of its own, so that two of one name don't meet.
    func keep(_ data: Data, as path: String) throws -> URL {
        // Only the name is taken from what the other computer said, never a way out of the folder.
        let last = (path as NSString).lastPathComponent
        let name = last.isEmpty || last == "." || last == ".." || last.contains("/") ? "file" : last
        let place = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    func clear() {
        try? FileManager.default.removeItem(at: folder)
        folder = Fetched.fresh()
    }
}
