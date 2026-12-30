import AppKit
import QuickLookThumbnailing
import StarfenKit
import SwiftUI
import UniformTypeIdentifiers

/// Small pictures of files, as the Finder has them: what is really in a file, or else the system's sign for its kind. Only
/// what is in sight is asked for, a few at a time, and what nobody looked at for long is let go of.
@MainActor final class Thumbs {
    static let shared = Thumbs()

    /// How large a picture is made, on its longer side.
    enum Size: CGFloat { case line = 40, tile = 112, card = 220, whole = 720 }

    /// Somebody who waits for a picture. Nobody does anymore once it is over.
    final class Wish {
        fileprivate let piece: Showpiece
        fileprivate let size: Size
        fileprivate let desk: FileDesk
        fileprivate var done: ((CGImage?) -> Void)?

        fileprivate init(_ piece: Showpiece, _ size: Size, _ desk: FileDesk, _ done: @escaping (CGImage?) -> Void) {
            (self.piece, self.size, self.desk, self.done) = (piece, size, desk, done)
        }

        func end() { done = nil }
    }

    private final class Kept { let image: CGImage; init(_ image: CGImage) { self.image = image } }

    /// The most of another computer's pictures that is brought here only to show it small.
    private static let mostToBring = 4_000_000

    private let kept = NSCache<NSString, Kept>()
    private var without: Set<String> = []
    private var waiting: [Wish] = []
    private var running = 0
    private var signs: [String: CGImage] = [:]

    private init() {
        kept.totalCostLimit = 96 << 20
        NotificationCenter.default.addObserver(self, selector: #selector(clear), name: Memory.isShort, object: nil)
    }

    @objc private func clear() { kept.removeAllObjects() }

    private static func key(_ piece: Showpiece, _ size: Size) -> String { "\(Int(size.rawValue))\n\(piece.mark)" }

    /// The picture of a file, if it is at hand. A larger one does for a small place, and a smaller one until the right one is there.
    func picture(of piece: Showpiece, _ size: Size, orAny: Bool = false) -> CGImage? {
        if let own = kept.object(forKey: Self.key(piece, size) as NSString) { return own.image }
        guard orAny else { return nil }
        for other in [Size.whole, .card, .tile, .line] where other != size {
            if let near = kept.object(forKey: Self.key(piece, other) as NSString) { return near.image }
        }
        return nil
    }

    /// Asks for the picture of a file. One that has none is told with nil, if that isn't known already: it goes by its sign.
    func ask(for piece: Showpiece, _ size: Size, on desk: FileDesk, _ done: @escaping (CGImage?) -> Void) -> Wish? {
        guard piece.entry.kind != .folder, !without.contains(piece.mark) else { return nil }
        // Of another computer's files only the small pictures are brought for this. The rest is brought to look at it.
        guard desk.url(of: piece) != nil || (piece.entry.kind == .image && piece.entry.bytes <= Self.mostToBring) else { return nil }
        let wish = Wish(piece, size, desk, done)
        waiting.append(wish)
        next()
        return wish
    }

    /// What was asked for last is made first: it is what the user looks at now.
    private func next() {
        while running < 4, let wish = waiting.popLast() {
            guard wish.done != nil else { continue }
            running += 1
            Task {
                let image = await make(wish)
                running -= 1
                if let image {
                    kept.setObject(Kept(image), forKey: Self.key(wish.piece, wish.size) as NSString, cost: image.bytesPerRow * image.height)
                }
                wish.done?(image)
                next()
            }
        }
        if running == 0, waiting.isEmpty, without.count > 4000 { without.removeAll() }
    }

    private func make(_ wish: Wish) async -> CGImage? {
        guard let file = try? await wish.desk.bring(wish.piece) else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: wish.size.rawValue, height: wish.size.rawValue), scale: 2, representationTypes: .thumbnail)
        let image: CGImage? = await withCheckedContinuation { done in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { made, _ in done.resume(returning: made?.cgImage) }
        }
        if image == nil { without.insert(wish.piece.mark) }
        return image
    }

    /// Whether the system can show something of a file, and not only the sign of its kind.
    static func hasLook(_ file: URL) async -> Bool {
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 64, height: 64), scale: 1, representationTypes: .thumbnail)
        return await withCheckedContinuation { done in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { made, _ in done.resume(returning: made != nil) }
        }
    }

    // MARK: Signs

    /// The system's sign for a kind of file, or for a folder.
    static func sign(of entry: FileEntry) -> NSImage {
        if entry.kind == .folder { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: entry.ending) ?? .data)
    }

    /// The same for a layer, made once for each kind.
    func sign(of entry: FileEntry, _ size: Size) -> CGImage? {
        let key = "\(Int(size.rawValue))\n\(entry.kind == .folder ? "/" : entry.ending)"
        if let sign = signs[key] { return sign }
        var room = CGRect(x: 0, y: 0, width: size.rawValue * 2, height: size.rawValue * 2)
        let sign = Self.sign(of: entry).cgImage(forProposedRect: &room, context: nil, hints: nil)
        signs[key] = sign
        return sign
    }
}

/// A file, small: what is really in it, or the system's sign for its kind.
struct SmallLook: View {
    let piece: Showpiece
    let size: Thumbs.Size
    let radius: CGFloat
    @Environment(AppModel.self) private var model
    @State private var image: CGImage?
    @State private var wish: Thumbs.Wish?

    init(piece: Showpiece, _ size: Thumbs.Size, radius: CGFloat) {
        (self.piece, self.size, self.radius) = (piece, size, radius)
    }

    var body: some View {
        ZStack {
            if let image = image ?? Thumbs.shared.picture(of: piece, size, orAny: true) {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .transition(.opacity)
            } else if let sign = Thumbs.shared.sign(of: piece.entry, size) {
                Image(decorative: sign, scale: 2).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .animation(.easeOut(duration: 0.2), value: image == nil)
        .onChange(of: piece.mark, initial: true) { was, _ in
            wish?.end()
            let ready = Thumbs.shared.picture(of: piece, size)
            // Of a file that changed, the picture stays until the new one is there.
            if ready != nil || !was.hasPrefix(piece.id + "\n") { image = ready }
            wish = ready == nil ? Thumbs.shared.ask(for: piece, size, on: model.desk) { image = $0 } : nil
        }
        .onDisappear { wish?.end() }
    }
}

/// A file as a card of a fixed size shows it: the middle of a picture, the top of a page, or the sign of its kind.
struct SmallFill: View {
    let piece: Showpiece
    var isLarge = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var image: CGImage?
    @State private var wish: Thumbs.Wish?

    var body: some View {
        let size: Thumbs.Size = isLarge ? .whole : .card
        let part: Alignment = [.image, .video].contains(piece.entry.kind) ? .center : .top
        ZStack(alignment: part) {
            Rectangle().fill(theme.ink.opacity(0.06))
            if let image = image ?? Thumbs.shared.picture(of: piece, size, orAny: true) {
                Color.clear.overlay(alignment: part) { Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
                    .transition(.opacity)
            } else if let sign = Thumbs.shared.sign(of: piece.entry, .tile) {
                Image(decorative: sign, scale: 2).resizable().aspectRatio(contentMode: .fit).padding(14).frame(maxHeight: .infinity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: image == nil)
        .onChange(of: piece.mark, initial: true) { was, _ in
            wish?.end()
            let ready = Thumbs.shared.picture(of: piece, size)
            // Of a file that changed, the picture stays until the new one is there.
            if ready != nil || !was.hasPrefix(piece.id + "\n") { image = ready }
            wish = ready == nil ? Thumbs.shared.ask(for: piece, size, on: model.desk) { image = $0 } : nil
        }
        .onDisappear { wish?.end() }
    }
}
