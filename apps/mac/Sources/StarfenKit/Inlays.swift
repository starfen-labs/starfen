import Foundation
import Synchronization
import UniformTypeIdentifiers

/// Pictures and files that came inside of a message, as letters: `data:image/png;base64,…`. An agent in a terminal keeps
/// them so. Each is written down once, and goes by a short name from then on: a talk is read again and again.
public final class Inlays: Sendable {
    public static let shared = Inlays(in: FileManager.default.temporaryDirectory.appendingPathComponent("Starfen-inlays-\(UUID().uuidString)"))
    private static let sign = "inlay."

    private let folder: URL
    private let kept = Mutex<Set<String>>([])

    public init(in folder: URL) { self.folder = folder }

    /// Writes down what an address holds, and says what it is called here. Nil for any other address.
    public func keep(_ address: String) -> String? {
        guard address.hasPrefix("data:"), let comma = address.utf8.firstIndex(of: UInt8(ascii: ",")) else { return nil }
        let head = address[..<comma].dropFirst(5)
        guard head.hasSuffix(";base64") else { return nil }
        let kind = head.split(separator: ";").first.map(String.init) ?? ""
        let ending = UTType(mimeType: kind)?.preferredFilenameExtension ?? "bin"
        let name = "\(Self.sign)\(Self.mark(address)).\(ending)"
        if kept.withLock({ $0.contains(name) }) { return name }
        guard let data = Data(base64Encoded: Data(address.utf8[address.utf8.index(after: comma)...])), !data.isEmpty else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        } catch {
            return nil
        }
        kept.withLock { _ = $0.insert(name) }
        return name
    }

    /// Where one is, by its name here.
    public func url(of name: String) -> URL? {
        kept.withLock { $0.contains(name) } ? folder.appendingPathComponent(name) : nil
    }

    public func clear() {
        kept.withLock { $0 = [] }
        try? FileManager.default.removeItem(at: folder)
    }

    /// What tells an address from any other. Of the millions of letters that a picture has, a few hundred are enough for that.
    private static func mark(_ address: String) -> String {
        var address = address
        return address.withUTF8 { letters in
            var sum: UInt64 = 0xcbf2_9ce4_8422_2325
            func add(_ letter: UInt8) { sum = (sum ^ UInt64(letter)) &* 0x100_0000_01b3 }
            withUnsafeBytes(of: letters.count) { $0.forEach(add) }
            letters.prefix(128).forEach(add)
            letters.suffix(256).forEach(add)
            for at in stride(from: 0, to: letters.count, by: max(1, letters.count / 512)) { add(letters[at]) }
            return String(sum, radix: 36)
        }
    }
}
