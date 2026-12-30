import StarfenKit
import SwiftUI

/// A file as it really is, with what there is to say about it and what can be done with it. It is the same beside the
/// list of files and over a talk. Of several that are picked it shows a stack.
struct FilePane: View {
    let pieces: [Showpiece]
    /// Whether it lies over the window by itself, and not beside the list.
    var floats = false
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var show = FileShow()

    private var piece: Showpiece? { pieces.count == 1 ? pieces[0] : nil }

    var body: some View {
        ZStack {
            if let piece {
                VStack(spacing: 0) {
                    FileHead(piece: piece, show: show, floats: floats, close: close)
                    FileStage(piece: piece, show: show)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    FileFoot(piece: piece)
                }
                .transition(.swaps)
            } else {
                PicksLook(pieces: pieces, close: close).transition(.swaps)
            }
        }
        .animation(Motion.quick, value: pieces.count > 1)
        .background {
            PictureLight(image: light, strength: theme.sky == .night ? 0.5 : 0.42)
                .clipShape(RoundedRectangle(cornerRadius: floats ? 22 : 18, style: .continuous))
        }
        .glass(floats ? .solid : .sheet, radius: floats ? 22 : 18)
        .onChange(of: piece?.mark, initial: true) { if let piece { show.turn(to: piece, on: model.desk) } }
        .task(id: piece?.mark) { if let piece { await show.open(piece, on: model.desk) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(piece.map { "A look at \($0.entry.name)" } ?? "\(pieces.count) that are picked")
    }

    /// Only a picture gives its light: the paper of a page is white, and says nothing.
    private var light: CGImage? {
        guard let piece else { return nil }
        return switch show.look {
        case .picture(let file): file.image
        case .video: show.small
        case .waits: [.image, .video].contains(piece.entry.kind) ? show.small : nil
        default: nil
        }
    }
}

/// Several files that are picked, as a stack of what is really in them, and what can be done with all of them at once.
private struct PicksLook: View {
    let pieces: [Showpiece]
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// How each one lies, from the top of the stack down.
    private static let lies: [(turn: Double, x: CGFloat, y: CGFloat)] = [(0, 0, 0), (-7, -16, 5), (6, 18, 3), (-13, -30, 12), (12, 32, 10)]

    var body: some View {
        let desk = model.desk
        let folders = pieces.count { $0.entry.kind == .folder }, files = pieces.count - folders
        let bytes = pieces.reduce(0) { $0 + $1.entry.bytes }
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text([folders == 0 ? "" : folders == 1 ? "1 folder" : "\(folders) folders", files == 0 ? "" : files == 1 ? "1 file" : "\(files) files"].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.ui(15, .semibold)).contentTransition(.numericText())
                    Text(bytes == 0 ? "Picked" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)).font(.ui(12).monospacedDigit()).foregroundStyle(theme.text3)
                }
                Spacer(minLength: 6)
                MenuButton(help: "More") { FileMenu.menu(for: pieces.map(\.entry), on: desk) } label: { RoundSign(symbol: "ellipsis") }
                Button(action: close) { RoundSign(symbol: "xmark") }.help("Close").accessibilityLabel("Close")
            }
            .buttonStyle(PressStyle())
            .padding(.init(top: 13, leading: 16, bottom: 11, trailing: 12))
            ZStack {
                ForEach(Array(pieces.prefix(Self.lies.count).enumerated()), id: \.element.id) { depth, piece in
                    let lies = Self.lies[depth]
                    SmallLook(piece: piece, .card, radius: 10)
                        .frame(maxWidth: 190, maxHeight: 190)
                        .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
                        .rotationEffect(.degrees(lies.turn))
                        .offset(x: lies.x, y: lies.y)
                        .zIndex(Double(-depth))
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
            HStack(spacing: 7) {
                if folders == 0 {
                    MenuButton(help: "Give them to an agent with what you say next") { FileMenu.agents(model) { desk.give(pieces, to: $0) } } label: { Text("Give to an agent") }
                }
                if desk.rights.contains(.remove) {
                    Button(desk.removes(pieces)) { desk.remove(pieces.map(\.entry)) }
                }
            }
            .buttonStyle(.star(.plain))
            .fixedSize()
            .padding(.init(top: 11, leading: 12, bottom: 12, trailing: 12))
        }
        .animation(Motion.quick, value: pieces.map(\.id))
    }
}

/// What it is called, what it is, and the way to close it.
private struct FileHead: View {
    let piece: Showpiece
    let show: FileShow
    let floats: Bool
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// What there is to say, from all of it to what matters most.
    private var facts: [String] {
        let entry = piece.entry
        let size = entry.bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file) : ""
        let when = entry.changed.map(model.clock.moment) ?? ""
        let all = [[entry.kindTitle, show.extra, size, when], [entry.kindTitle, show.extra, size], [entry.kindTitle, size], [entry.kindTitle]]
        return all.map { $0.filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(piece.entry.name).font(.ui(15, .semibold)).lineLimit(1).truncationMode(.middle).turns(piece.entry.name)
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in Text(fact).lineLimit(1) }
                }
                .font(.ui(12).monospacedDigit()).foregroundStyle(theme.text3)
                .turns(facts[0])
            }
            .help("\(piece.entry.name)\n\(facts[0])")
            Spacer(minLength: 6)
            if show.hasLetters { LettersSwitch(show: show).transition(.opacity) }
            MenuButton(help: "More") {
                FileMenu.menu(for: piece, on: model.desk, isInList: !floats)
            } label: {
                RoundSign(symbol: "ellipsis")
            }
            .buttonStyle(PressStyle())
            Button(action: close) { RoundSign(symbol: "xmark") }
                .buttonStyle(PressStyle())
                .keyboardShortcut(floats ? model.closesPanel : nil)
                .help("Close")
                .accessibilityLabel("Close")
        }
        .animation(Motion.quick, value: piece.entry.name + facts[0])
        .animation(Motion.quick, value: show.hasLetters)
        .padding(.init(top: 13, leading: 16, bottom: 11, trailing: 12))
    }
}

/// A small sign that can be pressed, on a round ground.
struct RoundSign: View {
    let symbol: String
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(theme.text2)
            .frame(width: 28, height: 28)
            .background(Circle().fill(theme.ink.opacity(isOver ? 0.15 : 0.08)))
            .contentShape(Circle())
            .hovers($isOver)
    }
}

/// Turns between how something looks and how it is written.
private struct LettersSwitch: View {
    let show: FileShow

    var body: some View {
        Segments(selection: Binding { show.showsLetters } set: { show.turnToLetters($0) }, options: [
            .init(value: false, title: "How it looks", symbol: "eye", light: .glacier),
            .init(value: true, title: "How it is written", symbol: "chevron.left.forwardslash.chevron.right", light: .glacier),
        ], height: 28)
    }
}

/// The file itself, as large as there is room for it.
struct FileStage: View {
    let piece: Showpiece
    let show: FileShow
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture

    /// For what the look will cover: it goes after that is there. With both of them half there, the pane would shine through.
    private static let under = AnyTransition.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.1).delay(0.18)))

    var body: some View {
        ZStack {
            // It hears of another file a moment later. Until then the one before stays, so that it can give way.
            if let shown = show.piece {
                if let small = show.standsIn {
                    ahead(small, of: shown.entry.kind).id(shown.id).transition(shown.entry.kind == .pdf || !show.isPainted ? Self.under : .opacity)
                }
                if show.showsLetters {
                    if let letters = show.letters { paper { LettersLook(letters: letters) }.transition(.opacity) }
                } else if let picture = show.picture {
                    PictureLook(image: picture.image, file: picture.file, size: show.size, drags: picture.file?.url)
                        .id(shown.id)
                        .transition(.opacity)
                } else {
                    look(of: shown).opacity(show.isPainted ? 1 : 0).transition(.opacity)
                }
            }
        }
        .animation(isPicture ? nil : .easeOut(duration: 0.18), value: show.turn)
        .animation(isPicture ? nil : .easeOut(duration: 0.18), value: show.isPainted)
        .overlay {
            if show.isComing, case .waits = show.look { Coming(name: model.world.machine.name).transition(.opacity) }
        }
    }

    @ViewBuilder private func look(of piece: Showpiece) -> some View {
        switch show.look {
        case .waits, .picture: EmptyView()
        case .page(let url):
            WebPreview(url: url, isStill: isPicture) { show.isSeen(url) }
                .background(Color(hex: 0xFBFBFD))
                .stepsBack(model.overlay != nil && model.overlay != .preview)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 10)
        case .letters(let letters): paper { LettersLook(letters: letters) }
        case .words(let text):
            ScrollView {
                MarkText(text: text, size: 14).frame(maxWidth: Page.column, alignment: .leading).padding(.init(top: 6, leading: 20, bottom: 20, trailing: 20)).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
        case .table(let rows): paper { TableLook(rows: rows) }
        case .pdf(let pages): PagesLook(pages: pages)
        case .video(let video): VideoLook(video: video) { show.isSeen(ObjectIdentifier(video.player)) }
        case .sound(let sound): SoundLook(sound: sound)
        case .system(let url):
            SystemLook(url: url, turn: show.turn) { show.isSeen(url) }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.horizontal, 10)
        case .inside(let things): InsideLook(things: things)
        case .far:
            FileSign(entry: piece.entry, words: "It’s on \(model.world.machine.name), and large.") {
                Button("Bring it here") { Task { await show.bring() } }.buttonStyle(.star(.plain))
            }
        case .sign(let words): FileSign(entry: piece.entry, words: words) { EmptyView() }
        }
    }

    /// The ground that letters stand on.
    private func paper(@ViewBuilder _ content: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return content().background(shape.fill(theme.well)).clipShape(shape).padding(.horizontal, 10)
    }

    /// The first page of something, or the first picture of a film, until all of it is there: where that will be, if it's known.
    @ViewBuilder private func ahead(_ small: CGImage, of kind: FileEntry.Kind) -> some View {
        let picture = Image(decorative: small, scale: 2).resizable()
        switch kind {
        case .pdf:
            GeometryReader { room in
                // As the system lays pages out: as wide as the pane, with margins that get smaller along with them.
                let share = room.size.width / 620, wide = room.size.width - 24 * share
                picture.frame(width: wide, height: wide * CGFloat(small.height) / CGFloat(max(1, small.width))).offset(x: 12 * share, y: 8 * share)
            }
            .clipped()
        case .video:
            picture.aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(14)
        default:
            picture.aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(20)
                .opacity(0.9)
        }
    }
}

/// Stands for a file that nothing can be seen of: the Mac's own sign for its kind, large, in the light of its colors.
struct FileSign<Then: View>: View {
    let entry: FileEntry
    let words: String
    @ViewBuilder let then: Then
    @Environment(\.theme) private var theme

    var body: some View {
        let sign = Thumbs.shared.sign(of: entry, .card)
        VStack(spacing: 0) {
            if let sign {
                Image(decorative: sign, scale: 2).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 148, maxHeight: 148)
                    .shadow(color: .black.opacity(0.28), radius: 16, y: 9)
                    .background {
                        RadialGradient(colors: [Brand.glacier.opacity(theme.sky == .night ? 0.34 : 0.3), Brand.violet.opacity(0.12), .clear], center: .center, startRadius: 10, endRadius: 210)
                            .frame(width: 420, height: 420)
                    }
            }
            Text(entry.kindTitle).font(.ui(16, .semibold)).padding(.top, 18)
            Text(words).font(.ui(12.5)).foregroundStyle(theme.text2).multilineTextAlignment(.center).lineSpacing(2).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
            then.padding(.top, 14)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What is in an archive, or in a folder: that is what there is to see of either.
private struct InsideLook: View {
    let things: [Inside]
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(things) { thing in
                    let folder = FilePath.folder(thing.path)
                    HStack(spacing: 10) {
                        if let sign = Thumbs.shared.sign(of: thing.entry, .line) {
                            Image(decorative: sign, scale: 2).resizable().aspectRatio(contentMode: .fit).frame(width: 24, height: 24)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(FilePath.name(thing.path)).font(.ui(13)).lineLimit(1).truncationMode(.middle)
                            if folder != "/" { Text(folder.dropFirst()).font(.ui(11)).foregroundStyle(theme.text3).lineLimit(1).truncationMode(.head) }
                        }
                        Spacer(minLength: 8)
                        if !thing.isFolder { Text(ByteCountFormatter.string(fromByteCount: Int64(thing.bytes), countStyle: .file)).font(.ui(11.5).monospacedDigit()).foregroundStyle(theme.text3) }
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 40)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.automatic)
    }
}

/// Says that a file of another computer is on its way.
private struct Coming: View {
    let name: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Bringing it from \(name.clipped(24))…").font(.ui(12, .medium))
        }
        .padding(.horizontal, 14).frame(height: 32)
        .glass(.solid, radius: 16)
        .comesLate()
    }
}

/// What most want to do with a file, under it.
private struct FileFoot: View {
    let piece: Showpiece
    @Environment(AppModel.self) private var model

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(open: FileMenu.opens(piece.entry), give: "Give to an agent", link: "Copy link")
            row(open: "Open", give: "Give to…", link: "Copy link")
            row(open: "Open", give: "Give…", link: "Link")
        }
        .padding(.init(top: 11, leading: 12, bottom: 12, trailing: 12))
    }

    private func row(open: String, give: String, link: String) -> some View {
        let desk = model.desk
        return HStack(spacing: 7) {
            Button(open) { desk.openInApp([piece]) }.id(open).transition(.opacity)
            MenuButton(help: "Give it to an agent with what you say next") {
                FileMenu.agents(model) { desk.give([piece], to: $0) }
            } label: {
                Text(give)
            }
            if !piece.address.isEmpty {
                Button(link) { desk.copyLink(to: piece) }.help("Whoever has the link can look at it in a browser").transition(.opacity)
            }
        }
        .buttonStyle(.star(.plain))
        .fixedSize()
        .animation(Motion.quick, value: open)
        .animation(Motion.quick, value: piece.address.isEmpty)
    }
}
