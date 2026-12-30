import Foundation

/// One thing that lies in a folder or in an archive, as far as a look into that tells of it.
public struct Inside: Equatable, Sendable, Identifiable {
    /// Its name with the folders that it is in: photos/beach.jpg.
    public var path: String
    public var bytes: Int
    public var isFolder: Bool

    public var id: String { path }
    public var entry: FileEntry { FileEntry(name: FilePath.name(path), kind: FileEntry.kind(of: FilePath.name(path), isFolder: isFolder)) }

    public init(path: String, bytes: Int = 0, isFolder: Bool = false) {
        (self.path, self.bytes, self.isFolder) = (path, bytes, isFolder)
    }
}

/// What is in a ZIP archive. The list of that stands at its end, so that nothing has to be unpacked to read it.
public enum Packed {
    /// Nobody reads a longer list.
    public static let most = 3000

    /// The files in an archive, in their own order. Nil if this isn't one, or if its list can't be read.
    public static func list(_ file: URL) -> [Inside]? {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped), data.count >= 22 else { return nil }
        // The last words of an archive say where its list is. A remark of up to 64 kB may stand after them.
        let first = max(0, data.count - 22 - 65_535)
        guard let end = stride(from: data.count - 22, through: first, by: -1).first(where: { data.number(at: $0, 4) == 0x0605_4b50 }),
              let count = data.number(at: end + 10, 2), var at = data.number(at: end + 16, 4), at < end
        else { return nil }
        var found: [Inside] = []
        for _ in 0..<min(count, most) {
            guard data.number(at: at, 4) == 0x0201_4b50, let marks = data.number(at: at + 8, 2), let bytes = data.number(at: at + 24, 4),
                  let name = data.number(at: at + 28, 2), let extra = data.number(at: at + 30, 2), let remark = data.number(at: at + 32, 2), at + 46 + name <= end
            else { return nil }
            let letters = data.subdata(in: (data.startIndex + at + 46)..<(data.startIndex + at + 46 + name))
            at += 46 + name + extra + remark
            // Old archives don't say in which letters their names are written.
            let isPlain = marks & 0x800 != 0
            guard let path = String(data: letters, encoding: .utf8) ?? (isPlain ? nil : String(data: letters, encoding: .isoLatin1)) else { continue }
            // What a Mac adds for itself isn't what anybody packed.
            guard !path.hasPrefix("__MACOSX/"), !FileNames.isJunk(FilePath.name(path)) else { continue }
            found.append(Inside(path: path.hasSuffix("/") ? String(path.dropLast()) : path, bytes: bytes, isFolder: path.hasSuffix("/")))
        }
        return found
    }
}

extension Data {
    /// A number of so many bytes, the smallest first.
    fileprivate func number(at place: Int, _ bytes: Int) -> Int? {
        guard place >= 0, place + bytes <= count else { return nil }
        return (0..<bytes).reduce(0) { $0 | Int(self[startIndex + place + $1]) << (8 * $1) }
    }
}
