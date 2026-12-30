import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture or a file that goes with a message. The server keeps it, and the message names it by its ID.
public struct Attachment: Identifiable, Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// On its way to the server.
        case giving
        /// The server has it.
        case kept
    }

    /// Its name here, from before the server has one for it.
    public var id: String
    /// What the server calls it, once it has it.
    public var file: String?
    public var name: String
    public var isPicture: Bool
    public var state: State

    public init(id: String, file: String? = nil, name: String, isPicture: Bool, state: State = .kept) {
        self.id = id
        self.file = file
        self.name = name
        self.isPicture = isPicture
        self.state = state
    }

    /// As a part of a message. nil until the server has it.
    public var part: JSON? {
        guard let file else { return nil }
        if isPicture { return ["type": "input_image", "file_id": .string(file)] }
        return ["type": "input_file", "file_id": .string(file), "filename": .string(name)]
    }

    /// Whether agents can look at a file of this name as a picture. A drawing in SVG is text to them.
    public static func isPicture(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        guard parts.count > 1, let ending = parts.last?.lowercased() else { return false }
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp"].contains(ending)
    }

    /// What came with something that was said: its pictures and files, as the server tells the message.
    public static func given(with message: JSON) -> [Attachment] {
        let id = message["id"].text
        return message["content"].array.enumerated().compactMap { index, part in
            let own = "\(id).\(index)"
            switch part["type"].text {
            case "input_image":
                // One that isn't in the server's keeping may be in the message itself.
                let file = part["file_id"].string ?? part["image_url"].string.flatMap(Inlays.shared.keep)
                return Attachment(id: own, file: file, name: part["filename"].string ?? "Picture", isPicture: true)
            case "input_file":
                let file = part["file_id"].string ?? part["file_data"].string.flatMap(Inlays.shared.keep)
                return Attachment(id: own, file: file, name: part["filename"].string ?? "File", isPicture: false)
            default:
                return nil
            }
        }
    }

    /// What is said, for the server: what goes with it first, and then the words. Without files it is the words.
    public static func message(_ text: String, with files: [Attachment]) -> JSON {
        let parts = files.compactMap(\.part)
        guard !parts.isEmpty else { return .string(text) }
        let words: [JSON] = text.isEmpty ? [] : [["type": "input_text", "text": .string(text)]]
        return [["type": "message", "role": "user", "content": .array(parts + words)]]
    }

    /// What a picture is called that has no name, such as one from the clipboard: after the time.
    public static func pastedName(at date: Date, ending: String = "png", calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "Picture %02d.%02d.%@", parts.hour ?? 0, parts.minute ?? 0, ending)
    }

    /// What a message is called by what goes with it, when it has no words: “map.html and 2 more”.
    public static func names(_ files: [Attachment]) -> String {
        guard let first = files.first else { return "" }
        return files.count == 1 ? first.name : "\(first.name) and \(files.count - 1) more"
    }
}

/// Pictures as they go to an agent: small enough, and of a kind that it can look at.
public enum Pictures {
    /// The longer side, in pixels. Agents make larger ones smaller anyway.
    public static let most = 2000
    /// A picture that is heavier than this is written again, even if it is small enough.
    public static let heavy = 3_000_000
    private static let kept: [String: String] = ["public.png": "png", "public.jpeg": "jpg", "com.compuserve.gif": "gif", "org.webmproject.webp": "webp"]

    /// A picture that is small enough, with the name that fits what it is now. What isn't a picture comes back as it is.
    public static func fitted(_ data: Data, name: String) -> (data: Data, name: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int
        else { return (data, name) }
        let kind = (CGImageSourceGetType(source) as String?) ?? ""
        let fits = max(width, height) <= most
        // One that an agent can take as it is stays so: a screenshot is sharp because nothing was done to it.
        if fits, kept[kind] != nil, data.count < heavy || kind == "public.png" || kind == "com.compuserve.gif" { return (data, name) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(most, max(width, height)),
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return (data, name) }
        // What was a PNG stays one, as its lines are sharp. A photo becomes a JPEG, which is far lighter.
        let isSharp = kind == "public.png"
        let written = NSMutableData()
        let type = (isSharp ? UTType.png : UTType.jpeg).identifier as CFString
        guard let target = CGImageDestinationCreateWithData(written, type, 1, nil) else { return (data, name) }
        CGImageDestinationAddImage(target, small, (isSharp ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]) as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return (data, name) }
        return (written as Data, renamed(name, ending: isSharp ? "png" : "jpg"))
    }

    /// A small copy of a picture to show, at most so many pixels on its longer side. nil for what isn't a picture.
    public static func small(_ data: Data, most: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: most,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The same name with another ending.
    static func renamed(_ name: String, ending: String) -> String {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1, let last = parts.last, !last.contains(" "), last.count <= 5 else { return "\(name).\(ending)" }
        return parts.dropLast().joined(separator: ".") + "." + ending
    }
}
