import StarfenKit
import SwiftUI
import UniformTypeIdentifiers

/// The sign for a file by what its name says it is.
private func glyph(for name: String) -> String {
    switch FileEntry.kind(of: name) {
    case .image: "photo"
    case .pdf: "doc.richtext"
    case .sheet: "tablecells"
    case .code, .page, .style, .data: "chevron.left.forwardslash.chevron.right"
    case .text: "doc.text"
    default: "doc"
    }
}

/// What goes with the next message, in the box it is written in: a small picture or a name, each with a way to take it off.
struct GivenStrip: View {
    let files: [Attachment]
    var remove: (String) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(files) { file in
                    GivenChip(file: file) { remove(file.id) }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            // Room for the buttons that stand over the corners.
            .padding(.top, 5)
            .padding(.trailing, 5)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
    }
}

private struct GivenChip: View {
    let file: Attachment
    var remove: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false
    /// Whether it is on its way for longer than a moment. Most are there before anybody could read that.
    @State private var isGiving = false

    private static let side: CGFloat = 54

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let picture = file.isPicture ? model.picture(of: file) : nil
        Group {
            // Its small copy takes a moment to make. The place for it is there at once.
            if picture != nil || (file.isPicture && file.state == .giving) {
                ZStack {
                    theme.ink.opacity(0.07)
                    if let picture { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
                }
                .frame(width: GivenChip.side, height: GivenChip.side)
                .animation(.easeOut(duration: 0.15), value: picture == nil)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: glyph(for: file.name)).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.text(.glacier))
                        .opacity(isGiving ? 0 : 1)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.glacier.opacity(0.16)))
                        .overlay { if isGiving { ProgressView().controlSize(.small) } }
                    Text(file.name).font(.ui(12, .medium)).foregroundStyle(theme.text)
                        .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                        .frame(maxWidth: 132, alignment: .leading)
                }
                .padding(.leading, 9).padding(.trailing, 12)
                .frame(height: GivenChip.side)
                .background(theme.ink.opacity(0.07))
            }
        }
        .opacity(isGiving ? 0.6 : 1)
        .clipShape(shape)
        .overlay {
            // A picture waits under its wheel. A file has the wheel where its sign is.
            if isGiving, file.isPicture { ProgressView().controlSize(.small) }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(theme.base)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(theme.text))
                    .contentShape(Circle().inset(by: -4))
            }
            .buttonStyle(PressStyle(scale: 0.85))
            .offset(x: 5, y: -5)
            .opacity(isOver ? 1 : 0.86)
            .help("Leave it out")
            .accessibilityLabel("Leave \(file.name) out")
        }
        .hovers($isOver)
        .help(isGiving ? "\(file.name) is on its way" : file.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(file.isPicture ? "Picture \(file.name)" : "File \(file.name)")
        .animation(Motion.quick, value: isGiving)
        .task(id: file.state) {
            if file.state == .giving, (try? await Task.sleep(for: .milliseconds(350))) == nil { return }
            isGiving = file.state == .giving
        }
    }
}

/// What came with something the user said, over the words: pictures as they look, and files by their names.
struct GivenFiles: View {
    let files: [Attachment]
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let pictures = files.filter(\.isPicture)
        let others = files.filter { !$0.isPicture }
        VStack(alignment: .trailing, spacing: 5) {
            if !pictures.isEmpty {
                Flow(spacing: 5, isTrailing: true) { ForEach(pictures) { picture($0, isAlone: pictures.count == 1) } }
            }
            if !others.isEmpty { Flow(spacing: 5, isTrailing: true) { ForEach(others) { name($0) } } }
        }
    }

    /// How large a picture is shown: as it is, if it isn't too large. Several stand in rows, all as high.
    static func size(of picture: CGSize, isAlone: Bool) -> CGSize {
        guard picture.width > 0, picture.height > 0 else { return CGSize(width: 132, height: 132) }
        if !isAlone { return CGSize(width: min(200, max(88, picture.width * 132 / picture.height)).rounded(), height: 132) }
        let share = min(1, 300 / picture.width, 300 / picture.height)
        // Of a long strip only the middle is seen, so that there is something to see.
        return CGSize(width: max(56, picture.width * share).rounded(), height: max(56, picture.height * share).rounded())
    }

    private func look(at file: Attachment, _ place: CGRect?) { model.look(at: file, among: files, place: place) }

    private func picture(_ file: Attachment, isAlone: Bool) -> some View {
        LookButton(help: file.name, cursor: .zoomIn) { look(at: file, $0) } label: { look(of: file, isAlone: isAlone) }
            .accessibilityLabel("Picture \(file.name)")
    }

    @ViewBuilder private func look(of file: Attachment, isAlone: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let picture = model.picture(of: file)
        if let whole = picture?.size ?? file.file.flatMap({ model.pictureSizes[$0] }) {
            // One that was seen before has its room at once, so that nothing moves when it comes.
            let size = GivenFiles.size(of: whole, isAlone: isAlone)
            ZStack {
                if let picture {
                    Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fill).transition(.opacity)
                } else {
                    theme.ink.opacity(0.07)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .animation(.easeOut(duration: 0.2), value: picture == nil)
        } else {
            // Until it is known how large it is, or if it was deleted since: its place, with its name.
            HStack(spacing: 8) {
                Image(systemName: "photo").font(.system(size: 14, weight: .medium))
                Text(file.name).font(.ui(12.5, .medium)).lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(theme.text2)
            .padding(.horizontal, 13).frame(height: 38)
            .glass(.sheet, in: shape)
        }
    }

    private func name(_ file: Attachment) -> some View {
        LookButton(help: "Look at \(file.name)") { look(at: file, $0) } label: {
            HStack(spacing: 9) {
                Image(systemName: glyph(for: file.name)).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.text(.glacier))
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.glacier.opacity(0.16)))
                Text(file.name).font(.ui(12.5, .medium)).foregroundStyle(theme.text)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 240, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.leading, 8).padding(.trailing, 14).frame(height: 44)
            .glass(.sheet, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityLabel("File \(file.name)")
    }
}

/// What the user said: what came with it, and under that the words in their bubble.
struct MineBubble: View {
    let text: String
    var files: [Attachment] = []
    var place = Talk.Place()

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            if !files.isEmpty { GivenFiles(files: files) }
            if !text.isEmpty {
                ChatBubble(isMine: true, place: place) {
                    MarkText(text: text, voice: .mine)
                }
            }
        }
    }
}

/// Lets files be dropped on a talk: they go into its box, for the next message.
struct TakesFiles: ViewModifier {
    /// The box that gets them. Without one, nothing can be dropped here.
    let box: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.pagePlace) private var place
    @State private var isOver = false

    func body(content: Content) -> some View {
        if let box {
            content
                .onDrop(of: [.fileURL, .image], isTargeted: $isOver) { providers in
                    model.take(providers, for: box)
                    return true
                }
                .overlay {
                    if isOver || model.dropping == box {
                        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                        ZStack {
                            shape.fill(Brand.glacier.opacity(0.1))
                            shape.strokeBorder(Brand.glacier.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                            HStack(spacing: 9) {
                                Image(systemName: "arrow.down.to.line").font(.system(size: 14, weight: .semibold))
                                Text("Drop it here to give it with what you say next").font(.ui(14, .semibold))
                            }
                            .foregroundStyle(theme.text)
                            .padding(.horizontal, 18).frame(height: 42)
                            .glass(.solid, radius: 21)
                        }
                        .padding(10)
                        .padding(.horizontal, place.margin)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .animation(Motion.quick, value: isOver || model.dropping == box)
        } else {
            content
        }
    }
}
