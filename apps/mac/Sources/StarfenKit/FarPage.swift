import Foundation

/// A page of another computer, shown through the connection that the app has to it.
/// No link is made for it: what the page asks for is fetched with the key that this device has.
public enum FarPage {
    /// The scheme of the addresses that the app answers by itself, with what the other computer gives.
    public static let scheme = "starfen-far"
    /// The most of one file that is brought here for a page.
    public static let most = 64 << 20

    /// Where a web view loads a file of the other computer, named as WebDAV names it: `/host/Users/mia/site/map.html`.
    public static func address(of path: String) -> URL? {
        guard path.hasPrefix("/"), path.count > 1 else { return nil }
        return URL(string: "\(scheme)://page" + StarfenClient.encoded(path))
    }

    /// The file that an address names, as WebDAV names it. Nil for what isn't such an address, or doesn't name it plainly.
    public static func path(of url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        // The path comes decoded, so a way up that was written as `%2e%2e` shows here too.
        let path = url.path
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard path.hasPrefix("/"), !parts.isEmpty, !parts.contains(".."), !parts.contains("."), !parts.dropLast().contains("") else { return nil }
        guard !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
        return path
    }

    /// The folder that a file lies in.
    public static func folder(of path: String) -> String {
        guard let cut = path.lastIndex(of: "/"), cut != path.startIndex else { return "/" }
        return String(path[..<cut])
    }

    /// The file that an address asks for, if it lies in the folder that the page may show.
    /// Nothing else of the computer is given to a page, whatever the page's own scripts ask for.
    public static func path(of url: URL, within folder: String) -> String? {
        guard let path = path(of: url), folder.count > 1 else { return nil }
        let root = folder.hasSuffix("/") ? folder : folder + "/"
        guard path.hasPrefix(root), path.count > root.count else { return nil }
        // What is hidden in the folder is no part of a page: keys, settings, the history of a project.
        guard !path.dropFirst(root.count).split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return nil }
        return path
    }

    /// What a file is, by its name, as a web view wants to be told.
    public static func kind(of name: String) -> String {
        let ending = name.split(separator: ".").count > 1 ? String(name.split(separator: ".").last ?? "").lowercased() : ""
        return kinds[ending] ?? "application/octet-stream"
    }

    /// The kinds that are text, so that their letters can be told right.
    public static func isText(_ kind: String) -> Bool {
        kind.hasPrefix("text/") || ["application/json", "application/xml", "image/svg+xml"].contains(kind)
    }

    private static let kinds: [String: String] = [
        "html": "text/html", "htm": "text/html", "css": "text/css", "js": "text/javascript", "mjs": "text/javascript",
        "json": "application/json", "map": "application/json", "xml": "application/xml", "txt": "text/plain", "md": "text/plain",
        "csv": "text/csv", "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
        "gif": "image/gif", "webp": "image/webp", "avif": "image/avif", "ico": "image/x-icon", "bmp": "image/bmp",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf",
        "mp4": "video/mp4", "webm": "video/webm", "mov": "video/quicktime", "mp3": "audio/mpeg", "wav": "audio/wav",
        "m4a": "audio/mp4", "ogg": "audio/ogg", "pdf": "application/pdf", "wasm": "application/wasm",
    ]

    /// What tells that the files of a page's folder changed: the page, and what lies beside it and it may show.
    public static func mark(of entries: [DavEntry]) -> String {
        entries.filter { entry in
            !entry.isFolder && PageWatch.kinds.contains(entry.name.split(separator: ".").last.map { $0.lowercased() } ?? "")
        }
        .sorted { $0.path < $1.path }
        // The tag tells a change within a second. Without one, the time and the size have to do.
        .map { "\($0.name)|\($0.tag.isEmpty ? "\($0.changed?.timeIntervalSince1970 ?? 0)" : $0.tag)|\($0.size)" }
        .joined(separator: "\n")
    }
}

/// The folders of another computer, to choose where work begins there.
public enum FarFolders {
    /// The folders of a listing that a person chooses among: none that are hidden, in the order of the Finder.
    public static func names(in entries: [DavEntry]) -> [String] {
        var seen = Set<String>()
        // Two names that read the same are one row: a list is drawn by its names.
        return entries.filter { $0.isFolder && !$0.name.hasPrefix(".") }.map(\.name).filter { seen.insert($0).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The folder above, if there is one.
    public static func above(_ path: String) -> String? {
        guard path.count > 1, let cut = path.lastIndex(of: "/") else { return nil }
        return cut == path.startIndex ? "/" : String(path[..<cut])
    }

    /// A folder inside another.
    public static func inside(_ path: String, _ name: String) -> String {
        path.hasSuffix("/") ? path + name : path + "/" + name
    }
}
