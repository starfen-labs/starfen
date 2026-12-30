import StarfenKit
import SwiftUI

/// The files that this computer shares and that agents work with: a folder at a time, and beside it the file that is
/// picked, as it really is.
struct FilesPlace: View {
    @Environment(AppModel.self) private var model
    @State private var width: CGFloat = 770

    var body: some View {
        let desk = model.desk
        let beside = desk.beside
        HStack(spacing: 0) {
            FilesPage(isBeside: !beside.isEmpty)
            if !beside.isEmpty {
                PaneEdge(width: width)
                FilePane(pieces: beside) { desk.closePane() }
                    .frame(width: Self.pane(desk.look.share, in: width))
                    .padding(.trailing, 14)
                    .padding(.bottom, 14)
                    // It comes from beyond the edge as fast as the list makes room, and all that is in it comes along.
                    .geometryGroup()
                    .transition(.offset(x: Self.pane(desk.look.share, in: width) + 24))
            }
        }
        .overlay(alignment: .bottom) { FilesNote() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// How wide the preview is: as the user pulled it, while the list keeps room for its names.
    static func pane(_ share: CGFloat, in width: CGFloat) -> CGFloat {
        min(max(width * share, 320), max(320, width - 330)).rounded()
    }
}

/// Between the list and the preview: a hand pulls it to either side.
private struct PaneEdge: View {
    let width: CGFloat
    @Environment(AppModel.self) private var model
    @State private var from: CGFloat?

    var body: some View {
        Color.clear
            .frame(width: 10)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = from ?? FilesPlace.pane(model.desk.look.share, in: width)
                        from = start
                        model.desk.look.share = FilesPlace.pane((start - drag.translation.width) / max(1, width), in: width) / max(1, width)
                    }
                    .onEnded { _ in from = nil }
            )
            .onTapGesture(count: 2) { withAnimation(Motion.fold) { model.desk.look.share = FileDesk.Look().share } }
            .accessibilityHidden(true)
    }
}

/// The folder that is open: its name and what can be done there, and under that its files on one sheet.
private struct FilesPage: View {
    /// Whether the preview stands beside it.
    let isBeside: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let desk = model.desk
        VStack(alignment: .leading, spacing: 14) {
            FilesHead()
            if let lack = desk.lack {
                NoShared(lack: lack).transition(.swaps)
                Spacer(minLength: 0)
            } else {
                Shelf(desk: desk, shown: Shelf.Shown(rows: desk.rows, groups: desk.groups, isGrid: desk.look.isGrid, turn: desk.turn, picks: desk.picks, renaming: desk.renaming))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay { FilesEmpty() }
                    .glass(.sheet, radius: 18)
                    .transition(.swaps)
            }
        }
        .animation(Motion.quick, value: desk.lack)
        .padding(.leading, 22)
        .padding(.trailing, isBeside ? 4 : 22)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .column(desk.look.isGrid ? .infinity : 920)
    }
}

/// What the open folder is called and where it is, and the few things to do there. It is as high in every folder, so that
/// the files under it stay where they are.
private struct FilesHead: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let files = model.world.files
        let isInside = files.crumbs.count > 1
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if isInside {
                    let above = files.crumbs[files.crumbs.count - 2]
                    Button { model.desk.up() } label: { sign("chevron.left") }
                        .help("Back to “\(above)” (⌘↑)")
                        .accessibilityLabel("Back to \(above)")
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                Text(files.crumbs.last ?? "Files").font(.ui(28, .bold)).tracking(-0.7).lineLimit(1).truncationMode(.middle)
                    .id(files.path)
                    .transition(.swaps)
                Spacer(minLength: 8)
                if model.desk.lack == nil { acts }
            }
            HStack(spacing: 8) {
                if isInside { Crumbs(crumbs: files.crumbs) }
                HStack(spacing: 6) {
                    if files.workingHere != nil { StatusDot(light: .green, size: 6) }
                    Text(about(files)).lineLimit(1).truncationMode(.middle)
                }
                .foregroundStyle(isInside && files.workingHere == nil ? theme.text3 : theme.text2)
                .layoutPriority(-1)
                // Where the shared folder is, and right beside that the way to another one.
                if !isInside, files.place == "shared", model.desk.lack == nil {
                    Button { model.chooseShared() } label: {
                        Text("Change…").fontWeight(.medium).foregroundStyle(theme.text(.glacier)).contentShape(Rectangle())
                    }
                    .help("Share another folder")
                }
            }
            .font(.ui(13))
            .frame(height: 22)
            .padding(.leading, isInside ? 42 : 0)
            .id(files.path)
            .transition(.swaps)
        }
        .buttonStyle(PressStyle())
        .animation(Motion.quick, value: files.crumbs)
    }

    /// The few things to do in a folder.
    @ViewBuilder private var acts: some View {
        let desk = model.desk
        MenuButton(help: "How it is ordered") { FileMenu.looks(desk) } label: { sign("arrow.up.arrow.down") }
        Button {
            desk.look.isGrid.toggle()
        } label: {
            sign(desk.look.isGrid ? "list.bullet" : "square.grid.2x2")
        }
        .help(desk.look.isGrid ? "Show it as a list" : "Show it as pictures")
        .accessibilityLabel(desk.look.isGrid ? "Show it as a list" : "Show it as pictures")
        if desk.rights.contains(.change) {
            Button { desk.makeFolder() } label: { sign("folder.badge.plus") }.help("New folder (⇧⌘N)").accessibilityLabel("New folder").transition(.opacity)
        }
        if desk.rights.contains(.add) {
            Button { desk.choose() } label: { sign("plus") }.help("Add files from this Mac").accessibilityLabel("Add files").transition(.opacity)
        }
    }

    private func sign(_ symbol: String) -> some View {
        CapsuleControl(square: true) { Image(systemName: symbol).font(.system(size: 12.5, weight: .semibold)).turns(symbol, alignment: .center) }
            .animation(Motion.quick, value: symbol)
    }

    /// What the place is, or what is in the folder, in a line under its name.
    private func about(_ files: Files) -> String {
        if let agent = files.workingHere, let name = model.world.agent(agent)?.name { return "\(name) is working here" }
        if model.desk.isGiven { return "What you gave to agents along with your words." }
        if files.crumbs.count <= 1 {
            guard files.place == "shared" else { return "What Starfen may read on \(model.home)." }
            return model.desk.lack == nil ? model.world.machine.shared ?? "" : "One folder, on all of your devices."
        }
        if files.isReading { return "" }
        let folders = model.desk.rows.count { $0.kind == .folder }, others = model.desk.rows.count - folders
        let words = [folders == 0 ? "" : folders == 1 ? "1 folder" : "\(folders) folders", others == 0 ? "" : others == 1 ? "1 file" : "\(others) files"].filter { !$0.isEmpty }
        return words.isEmpty ? "empty" : words.joined(separator: ", ")
    }
}

/// The folders that the open one is in. A click goes there, and files can be dropped on each of them.
private struct Crumbs: View {
    let crumbs: [String]
    @Environment(\.theme) private var theme

    var body: some View {
        // Of a long way only its end is told. The rest is a click further up.
        let around = Array(crumbs.dropLast().enumerated())
        ViewThatFits(in: .horizontal) {
            way(around.suffix(4), isCut: around.count > 4)
            way(around.suffix(2), isCut: around.count > 2)
            way(around.suffix(1), isCut: around.count > 1)
        }
        .frame(height: 22)
    }

    private func way(_ part: ArraySlice<(offset: Int, element: String)>, isCut: Bool) -> some View {
        HStack(spacing: 1) {
            Text(isCut ? "in …" : "in").foregroundStyle(theme.text3)
            ForEach(Array(part), id: \.offset) { index, name in
                if index != part.first?.offset || isCut { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(theme.text3) }
                Crumb(index: index, name: name)
            }
        }
    }

    private struct Crumb: View {
        let index: Int
        let name: String
        @Environment(AppModel.self) private var model
        @Environment(\.theme) private var theme
        @State private var isOver = false
        @State private var isTarget = false

        var body: some View {
            Button {
                model.desk.open(crumb: index)
            } label: {
                Text(name).font(.ui(13, .medium)).foregroundStyle(isOver || isTarget ? theme.text : theme.text2).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 180).fixedSize()
                    .padding(.horizontal, 6).frame(height: 22)
                    .background(Capsule().fill(isTarget ? Brand.glacier.opacity(0.35) : isOver ? theme.hovered : .clear))
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .hovers($isOver)
            .animation(Motion.quick, value: isTarget)
            .onDrop(of: [.fileURL], isTargeted: $isTarget) { providers in
                let desk = model.desk
                let folder = FileDesk.Spot(place: desk.spot.place, crumbs: Array(desk.spot.crumbs.prefix(index + 1))).path
                if !desk.dragged.isEmpty { desk.move(desk.dragged, to: folder) } else { model.files(from: providers) { desk.add($0, to: folder) } }
                return true
            }
        }
    }
}

/// What stands where there are no files.
private struct FilesEmpty: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let desk = model.desk, isEmpty = desk.rows.isEmpty, isReading = model.world.files.isReading
        ZStack {
            if isEmpty, isReading {
                ProgressView().controlSize(.small).comesLate()
            } else if isEmpty {
                VStack(spacing: 6) {
                    Text(desk.isGiven ? "Nothing given yet" : "Nothing here yet").font(.ui(15, .semibold))
                    Text(words(desk)).font(.ui(12.5)).foregroundStyle(theme.text2).multilineTextAlignment(.center)
                }
                .padding(24)
                .allowsHitTesting(false)
                .transition(.swaps)
            }
        }
        .animation(Motion.quick, value: [isEmpty, isReading])
    }

    private func words(_ desk: FileDesk) -> String {
        if desk.isGiven { return "What you give to an agent with a message shows here." }
        return desk.rights.contains(.add) ? "Drop files in, or add them with the plus." : "This folder is empty."
    }
}

/// What stands where the shared folder would: a new Starfen has none, and one that was chosen can go away. The user says
/// which one it is from now on.
private struct NoShared: View {
    let lack: SharedLack
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var title: String {
        guard lack != .unset, let shared = model.world.machine.shared else { return "No shared folder yet" }
        return "“\(FilePath.name(shared))” can’t be opened"
    }

    private var words: String {
        switch lack {
        case .unset: "Choose one folder on \(model.home). What’s in it is on your other devices at once, and agents can put what they make there."
        case .gone(let why): why
        case .closed where model.reach == nil: "macOS doesn’t let Starfen look into it. Choose it again to allow that, or allow it in System Settings, under Files & Folders."
        case .closed: "That computer doesn’t let Starfen look into it. Allow it there, or choose another folder."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if lack != .unset { StatusDot(light: .ember) }
                Text(title).font(.ui(14, .semibold)).lineLimit(1).truncationMode(.middle)
            }
            if lack != .unset, let shared = model.world.machine.shared {
                Text(shared).font(.code(12)).foregroundStyle(theme.text3).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Text(words)
                .font(.ui(12.5)).lineSpacing(2).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(lack == .closed && model.reach == nil ? "Choose it again…" : "Choose a folder…") { model.chooseShared() }
                    .buttonStyle(.star(.plain, size: .regular))
                if lack == .closed, model.reach == nil {
                    Button("System Settings…") { model.openFilePrivacy() }.buttonStyle(.star(.quiet, size: .regular))
                }
            }
            .padding(.top, 6)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(.sheet, radius: 18)
    }
}

/// What was just done, at the foot of the page, with the way to take it back.
private struct FilesNote: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let desk = model.desk
        ZStack {
            if let busy = desk.busy {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(busy).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 16)
                .modifier(Plate())
            } else if let note = desk.note {
                HStack(spacing: 12) {
                    if note.isProblem { StatusDot(light: .ember) }
                    Text(note.text).lineLimit(2).truncationMode(.middle)
                    if note.canUndo {
                        Button("Undo") { desk.takeBack() }.buttonStyle(.star(.plain, size: .small)).help("Undo (⌘Z)")
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, note.canUndo ? 6 : 16)
                .modifier(Plate())
                .id(note.id)
            }
        }
        .padding(.bottom, 26)
        .padding(.horizontal, 30)
        .animation(Motion.arrive, value: desk.busy)
    }

    private struct Plate: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.ui(12.5, .medium))
                .frame(minHeight: 36)
                .glass(.solid, radius: 18)
                .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.12))))
        }
    }
}

// MARK: The list at the left

/// The list at the left while the files are in front: the places there are, who else gets to them, and where to drop something.
struct FilesSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    private func icon(_ place: Place) -> String {
        switch place.id {
        case "shared": "square.and.arrow.up"
        case "host": "laptopcomputer"
        case FileDesk.Spot.given: "paperclip"
        case "links": "link"
        default: "folder"
        }
    }

    var body: some View {
        let files = model.world.files
        VStack(alignment: .leading, spacing: 2) {
            SideHead("Places")
            ForEach(files.places) { place in
                SideRow(symbol: icon(place), title: place.title, key: place.note.isEmpty ? nil : place.note, isOn: files.place == place.id) {
                    model.desk.open(place: place.id)
                }
                .help(place.note.isEmpty ? place.title : "\(place.title), \(place.note)")
            }
            let others = model.world.devices.filter { !$0.isHere }
            if !others.isEmpty {
                SideHead("Gets to Shared")
                ForEach(others) { device in
                    HStack(spacing: 10) {
                        Image(systemName: device.kind.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text3).frame(width: 18)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(device.name).font(.ui(12.5)).foregroundStyle(theme.text2).lineLimit(1)
                            Text(device.files.isEmpty ? device.may.lowercased() : device.files).font(.ui(11)).foregroundStyle(theme.text3).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 8)
            VStack(spacing: 5) {
                Image(systemName: "arrow.down.to.line").font(.system(size: 14, weight: .medium)).foregroundStyle(theme.text2)
                Text("Drop anything here.\nIt’s on your phone at once.")
                    .font(.ui(11.5)).lineSpacing(2).multilineTextAlignment(.center).foregroundStyle(theme.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOver ? Brand.glacier.opacity(0.26) : theme.ink.opacity(0.06)))
            .scaleEffect(isOver ? 1.03 : 1)
            .animation(Motion.bounce, value: isOver)
            .padding(.bottom, 6)
            .onDrop(of: [.fileURL], isTargeted: $isOver) { providers in
                model.files(from: providers) { model.desk.share($0) }
                return true
            }
            .accessibilityLabel("Drop files here to share them")
        }
        .padding(.horizontal, 8)
    }
}

extension Device.Kind {
    var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .phone: "iphone"
        case .tablet: "ipad"
        case .script: "key"
        }
    }
}

extension AppModel {
    /// The files that something which was dropped stands for.
    func files(from providers: [NSItemProvider], then use: @escaping ([URL]) -> Void) {
        Task {
            var files: [URL] = []
            for provider in providers {
                if let url = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? URL {
                    files.append(url)
                } else if let data = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    files.append(url)
                }
            }
            if !files.isEmpty { use(files) }
        }
    }
}
