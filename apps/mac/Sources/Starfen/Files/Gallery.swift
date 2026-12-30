import AppKit
import StarfenKit
import SwiftUI

/// Files that are looked at over the window: the one that was clicked, and those that stand beside it there.
struct Gallery: Equatable {
    var pieces: [Showpiece]
    var index = 0
    /// Where the one that was clicked is, from the window's lower left. It grows out of there, and goes back.
    var from: CGRect?
    /// How wide each picture is for its height, as far as that is known.
    var shapes: [String: CGFloat] = [:]

    var piece: Showpiece { pieces[index] }

    /// What the head and the foot of the pane take, and what is free around a picture.
    private static let chrome: CGFloat = 112, margin: CGFloat = 14

    /// Where the pane lies in a room of this size. A picture has it in its own shape, and a page gets all there is.
    func place(in room: CGSize) -> CGRect {
        let most = CGSize(width: min(1080, room.width - 128), height: min(860, room.height - 56))
        var size = most
        switch piece.entry.kind {
        case .image, .video:
            let shape = shapes[piece.id] ?? 1.5
            let high = most.height - Self.chrome - Self.margin * 2
            size.width = max(440, min(most.width, high * shape + Self.margin * 2))
            size.height = max(340, min(most.height, (size.width - Self.margin * 2) / shape + Self.chrome + Self.margin * 2))
        case .sound: size = CGSize(width: 480, height: 400)
        case .archive, .other, .folder: size = CGSize(width: 460, height: 460)
        case .pdf, .document, .text, .code, .style, .data: size.width = min(most.width, 860)
        case .page, .sheet: break
        }
        size = CGSize(width: min(size.width, most.width).rounded(), height: min(size.height, most.height).rounded())
        return CGRect(x: ((room.width - size.width) / 2).rounded(), y: ((room.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }
}

extension AppModel {
    /// Looks at one of several files, over whatever the window shows.
    func look(at pieces: [Showpiece], from index: Int = 0, place: CGRect? = nil) {
        guard pieces.indices.contains(index) else { return }
        var shapes: [String: CGFloat] = [:]
        for piece in pieces where [.image, .video].contains(piece.entry.kind) {
            let shown = piece.attachment.flatMap { pictures[$0.id] ?? $0.file.flatMap { pictures[$0] } }?.size
            shapes[piece.id] = (desk.url(of: piece).flatMap(PictureFile.size) ?? shown).map { $0.width / max(1, $0.height) }
                ?? Thumbs.shared.picture(of: piece, .card, orAny: true).map { CGFloat($0.width) / CGFloat(max(1, $0.height)) }
        }
        gallery = Gallery(pieces: pieces, index: index, from: place, shapes: shapes)
        overlay = .preview
    }

    /// Looks at what came with a message. The others that came with it are an arrow key away.
    func look(at file: Attachment, among files: [Attachment], place: CGRect? = nil) {
        let files = files.filter { $0.file != nil }
        guard let index = files.firstIndex(where: { $0.id == file.id }) else { return }
        look(at: files.map { Showpiece(entry: FileEntry(name: $0.name, kind: FileEntry.kind(of: $0.name)), attachment: $0) }, from: index, place: place)
    }

    /// Looks at a file that an agent worked with, by its whole path. The others of the same step or turn come along.
    func look(atFile path: String, among paths: [String] = [], place: CGRect? = nil) {
        Task {
            let there: Showpiece?
            do { there = try await desk.piece(at: path) } catch { return tell(LiveSource.words(for: error, isLocal: isHere)) }
            guard let piece = there else { return tell("“\(FilePath.name(path))” isn’t there anymore.") }
            var pieces = [piece], index = 0
            // What was only named, and is gone since, isn't among them.
            for other in paths where other != path {
                guard let beside = try? await desk.piece(at: other), beside.entry.kind != .folder else { continue }
                pieces.append(beside)
            }
            pieces.sort { (paths.firstIndex(of: String($0.address.dropFirst(5))) ?? 0) < (paths.firstIndex(of: String($1.address.dropFirst(5))) ?? 0) }
            index = pieces.firstIndex(of: piece) ?? 0
            if piece.entry.kind == .folder { return show(folder: path) }
            look(at: pieces, from: index, place: place)
        }
    }

    /// Opens a folder of the computer that runs Starfen, by its whole path.
    func show(folder path: String) {
        (overlay, tab) = (nil, .files)
        desk.open(at: "/host" + path)
    }
}

extension AppModel {
    /// Follows a link in a text to a file. Agents name a place in it after its path, "map.html:12", and may leave out the
    /// folder that they work in.
    func look(linked link: String, place: CGRect?) {
        let plain = link.replacing(/(:\d+(-\d+)?|#L?\d+.*)+$/, with: "")
        guard let path = Live.whole(plain.removingPercentEncoding ?? plain, in: folderInSight, home: world.machine.home) else { return }
        look(atFile: path, place: place)
    }

    /// The folder of what is being read, where the files lie that it names: that of a piece of work, or of a skill.
    private var folderInSight: String {
        if tab == .work { return currentWork?.folder ?? "" }
        guard tab == .fen, fenView == .mind, mindTab == .skills, let openSkill else { return "" }
        return skillPages[openSkill]?.path ?? ""
    }
}

/// Something in a talk that a file can be looked at by: a click, and the look grows out of where this is.
struct LookButton<Label: View>: View {
    let help: String
    var cursor = PointerStyle.link
    let look: (CGRect?) -> Void
    @ViewBuilder let label: Label
    @State private var spot = WindowSpot()

    var body: some View {
        Button { look(spot.place) } label: { label }
            .buttonStyle(PressStyle(scale: 0.985))
            .located(by: spot)
            .pointerStyle(cursor)
            .help(help)
    }
}

/// What came of a turn: the files that it made or changed, as they look.
struct Results: View, Equatable {
    /// Each by its whole path, the newest first.
    let paths: [String]
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var found: [Showpiece]?

    static let height: CGFloat = 124
    private static let most = 4

    static func == (one: Results, other: Results) -> Bool { one.paths == other.paths }

    var body: some View {
        let pieces = found ?? model.desk.pieces(at: paths)
        let isAlone = pieces.count == 1 && pieces[0].entry.kind == .image
        // The last place tells of those that don't fit.
        let shown = pieces.count > Self.most ? Self.most - 1 : pieces.count
        HStack(alignment: .top, spacing: 10) {
            ForEach(pieces.prefix(shown)) { piece in
                LookButton(help: "Look at \(piece.entry.name)", cursor: .zoomIn) { place in
                    model.look(at: pieces, from: pieces.firstIndex(of: piece) ?? 0, place: place)
                } label: {
                    ResultCard(piece: piece, isAlone: isAlone)
                }
                .accessibilityLabel("Look at \(piece.entry.name)")
            }
            if pieces.count > shown {
                LookButton(help: "Look at the others") { place in model.look(at: pieces, from: shown, place: place) } label: {
                    Text("+\(pieces.count - shown)").font(.round(17, .semibold)).foregroundStyle(theme.text2)
                        .frame(width: ResultCard.size.width / 2, height: ResultCard.size.height)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.ink.opacity(0.07)))
                }
                .accessibilityLabel("Look at \(pieces.count - shown) more")
            }
        }
        .padding(.leading, Page.face)
        .padding(.top, pieces.isEmpty ? 0 : 10)
        .task(id: paths) {
            // What lies on another computer is asked for there. On this Mac it was looked up at once.
            guard !paths.allSatisfy({ model.desk.isOnThisMac($0) }) else { return }
            var all: [Showpiece] = []
            for path in paths {
                // Until somebody can be asked, they stand there by their names.
                if let piece = try? await untilAnswered({ try await model.desk.piece(at: path) }) { all.append(piece) }
            }
            if !Task.isCancelled { found = all }
        }
    }
}

/// One of the files that came of a turn: what is in it, and its name.
private struct ResultCard: View {
    let piece: Showpiece
    /// A picture that is all that came of it shows itself larger, in its own shape.
    let isAlone: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    static let size = CGSize(width: 130, height: 90)

    private var size: CGSize {
        guard isAlone, let own = model.desk.url(of: piece).flatMap(PictureFile.size) else { return Self.size }
        return GivenFiles.size(of: own, isAlone: true)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let size = size
        VStack(alignment: .leading, spacing: 5) {
            SmallFill(piece: piece, isLarge: isAlone)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
                .overlay { if piece.entry.kind != .image { shape.strokeBorder(theme.edge, lineWidth: 1) } }
                .scaleEffect(isOver ? 1.02 : 1)
            Text(piece.entry.name).font(.ui(11.5, .medium)).foregroundStyle(isOver ? theme.text : theme.text2)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: size.width, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onHover { isOver = $0 }
        .animation(Motion.quick, value: isOver)
    }
}

/// Where something is in the window, for what grows out of it, and for a menu under it.
final class WindowSpot {
    fileprivate(set) weak var view: NSView?

    /// Its place from the window's lower left. Nil while it isn't in a window.
    var place: CGRect? { view.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) } }
}

extension View {
    /// Has a spot know where this is.
    func located(by spot: WindowSpot) -> some View { background(SpotMark(spot: spot)) }
}

private struct SpotMark: NSViewRepresentable {
    let spot: WindowSpot

    final class Point: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var isFlipped: Bool { true }
    }

    func makeNSView(context: Context) -> Point { Point() }
    func updateNSView(_ view: Point, context: Context) { spot.view = view }
}

/// The files of the gallery, one at a time, over the window. The arrow keys go from one to the next.
struct GalleryPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture

    var body: some View {
        GeometryReader { space in
            if let gallery = model.gallery {
                let place = gallery.place(in: space.size)
                FilePane(pieces: [gallery.piece], floats: true) { model.overlay = nil }
                    .frame(width: place.width, height: place.height)
                    .position(x: place.midX, y: place.midY)
                if gallery.pieces.count > 1 {
                    arrow("chevron.left", "The one before (←)", .leftArrow, to: gallery.index - 1, of: gallery)
                        .position(x: place.minX / 2, y: place.midY)
                    arrow("chevron.right", "The next one (→)", .rightArrow, to: gallery.index + 1, of: gallery)
                        .position(x: (place.maxX + space.size.width) / 2, y: place.midY)
                    Text("\(gallery.index + 1) of \(gallery.pieces.count)").font(.ui(12, .medium).monospacedDigit()).foregroundStyle(theme.text2)
                        .contentTransition(.numericText(value: Double(gallery.index)))
                        .position(x: space.size.width / 2, y: (place.maxY + space.size.height) / 2)
                }
            }
        }
        .animation(isPicture ? nil : Motion.fold, value: model.gallery?.index)
    }

    private func arrow(_ symbol: String, _ help: String, _ key: KeyEquivalent, to index: Int, of gallery: Gallery) -> some View {
        let isThere = gallery.pieces.indices.contains(index)
        return Button {
            // It is another one now, and has no place to go back to.
            model.gallery = Gallery(pieces: gallery.pieces, index: index, shapes: gallery.shapes)
        } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.text)
                .frame(width: 38, height: 38)
                .glass(.solid, radius: 19)
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut(key, modifiers: [])
        .disabled(!isThere)
        .opacity(isThere ? 1 : 0.3)
        .help(help)
        .accessibilityLabel(help)
    }
}
