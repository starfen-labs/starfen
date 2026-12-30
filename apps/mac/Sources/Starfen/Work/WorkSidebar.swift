import StarfenKit
import SwiftUI

/// The list of all work: how to begin, who waits for the user, and the folders with the work in them. At its foot is the way
/// to what isn't in the list, and how much is left of the plans.
struct WorkSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.pagePlace) private var place
    @State private var last = Last<Shown>()

    private struct Shown {
        var list: WorkList, waiting: [String], unseen: Set<String>
        /// The one that is looked at, and those that stand side by side.
        var open: String?, beside: Set<String>
    }

    private var now: Shown {
        let board = model.board, list = board.list(board.sorted), isBeside = model.workView == .beside && !board.showsHistory
        board.drawn = list
        return Shown(
            list: list, waiting: board.waiting(model.world.waiting), unseen: model.unseen,
            open: board.showsHistory ? nil : model.currentOutline?.id, beside: isBeside ? Set(board.columns.works) : []
        )
    }

    var body: some View {
        let shown = last.read(in: place) { now }
        VStack(spacing: 0) {
            NewWorkButton().padding(.bottom, 8)
            NeedsYou(works: shown.waiting)
            ScrollView {
                WorkRows(list: shown.list, unseen: shown.unseen, open: shown.open, beside: shown.beside).equatable()
            }
            .scrollIndicators(.never)
            SideFoot()
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }
}

private struct NewWorkButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button { model.overlay = .newWork } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 13.5, weight: .medium)).foregroundStyle(theme.text(.violet))
                Text("New work").font(.ui(13, .semibold)).foregroundStyle(theme.text)
                Spacer(minLength: 4)
                Text("⌘N").font(.round(11, .medium)).foregroundStyle(theme.text3)
            }
            .padding(.leading, 11).padding(.trailing, 13)
            .frame(height: 36)
            .background(Capsule().fill(theme.hovered).opacity(isOver ? 1 : 0))
            .glass(.control, radius: 18, shadow: false)
            .background { CastShadow(shape: Capsule(), color: theme.shadow, strength: 0.36, isHollow: true) }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .hovers($isOver)
        .help("Give an agent something to do (⌘N)")
    }
}

// MARK: Who waits

/// Those that wait for the user, on a card of their own: who, and what they want. A press leads to the card in their talk.
private struct NeedsYou: View {
    let works: [String]
    @Held({ $0.currentOutline?.id }) private var open: String?
    @State private var showsAll = false
    @Environment(\.theme) private var theme

    /// More of them than this fold into a line.
    private static let most = 3

    var body: some View {
        let shown = showsAll ? works : Array(works.prefix(Self.most)), more = works.count - Self.most
        ZStack(alignment: .top) {
            if !works.isEmpty {
                let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text("Needs you").font(.ui(12.5, .bold)).foregroundStyle(theme.text(.ember))
                        Spacer(minLength: 4)
                        Text("\(works.count)").font(.round(11, .bold)).foregroundStyle(Brand.onAurora).monospacedDigit().contentTransition(.numericText())
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(Capsule().fill(Brand.ember))
                    }
                    .padding(.init(top: 8, leading: 12, bottom: 4, trailing: 10))
                    if shown.count > 6 {
                        ScrollView { lines(shown) }.scrollIndicators(.never).frame(height: 276)
                    } else {
                        lines(shown)
                    }
                    if more > 0 {
                        Button { showsAll.toggle() } label: {
                            Text(showsAll ? "Show less" : "\(more) more").font(.ui(12, .semibold)).foregroundStyle(theme.text(.ember))
                                .frame(maxWidth: .infinity, minHeight: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle(scale: 0.97))
                        .transition(.folds)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
                .background {
                    ZStack {
                        shape.fill(theme.sky == .day ? theme.chosen : theme.lit)
                        shape.fill(LinearGradient(colors: [Brand.ember.opacity(0.34), Brand.ember.opacity(0.17)], startPoint: .top, endPoint: .bottom))
                        shape.strokeBorder(Brand.ember.opacity(0.58), lineWidth: 1)
                    }
                    .shadow(color: Brand.ember.opacity(0.24 * theme.glow * 1.4), radius: 9, y: 5)
                }
                .padding(.bottom, 8)
                .transition(.folds)
            }
        }
        .animation(Motion.fold, value: works)
        .animation(Motion.fold, value: showsAll)
        .onChange(of: more > 0) { _, isMore in if !isMore { showsAll = false } }
    }

    private func lines(_ shown: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(shown, id: \.self) { id in KeptOutline(id: id) { NeedLine(work: $0, isOpen: id == open) }.transition(.folds) }
        }
    }
}

/// One that waits: who, and what it wants in one line.
private struct NeedLine: View {
    let work: Work
    let isOpen: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button { model.board.call(work.id) } label: {
            HStack(spacing: 9) {
                AgentIcon(agent: work.agent, name: model.agentName(for: work))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(work.title).font(.ui(13, .semibold)).foregroundStyle(theme.text)
                    wants.foregroundStyle(theme.text(.ember))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(theme.text(.ember))
                    .opacity(isOver ? 1 : 0.55).offset(x: isOver ? 2 : 0)
            }
            .padding(.leading, 5)
            .padding(.trailing, 9)
            .frame(height: 46)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous).fill(isOpen ? theme.chosen : theme.lit.opacity(isOver ? 0.6 : 0))
                    .animation(Motion.quick, value: isOpen)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .hovers($isOver)
        .help(asks)
        .accessibilityLabel("\(work.title) needs you. \(asks)")
    }

    private var asks: String {
        switch work.state.need {
        case .approval(let approval): approval.about.trimmingCharacters(in: .whitespacesAndNewlines)
        case .question(let question): question.text.plain
        case .there(let place, _): "Waits \(place)"
        case nil: ""
        }
    }

    @ViewBuilder private var wants: some View {
        if case .approval = work.state.need { Text(asks).font(.code(11)) } else { Text(asks).font(.ui(11.5)) }
    }
}

// MARK: The folders

/// What is in the list, one under the other. It is told only which pieces of work there are: what changes in one of them
/// is no change to a list that may be long.
private struct WorkRows: View, Equatable {
    let list: WorkList
    let unseen: Set<String>
    let open: String?
    let beside: Set<String>

    static func == (one: WorkRows, other: WorkRows) -> Bool {
        one.list == other.list && one.unseen == other.unseen && one.open == other.open && one.beside == other.beside
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(list.lines) { line in
                Group {
                    switch line.kind {
                    case .head(let folder, let name, let works, let isOpen):
                        FolderHead(folder: folder, name: name, works: works, isOpen: isOpen, unseen: unseen.intersection(works), open: open)
                    case .work(let work):
                        NamedRow(work: work, isSelected: work == open, isUnseen: unseen.contains(work), isBeside: beside.contains(work))
                    }
                }
                .frame(height: line.height, alignment: .top)
                .padding(.top, line.above)
                .transition(.folds)
            }
        }
        .animation(Motion.fold, value: list)
        .background(DropZone(zone: .list))
        .modifier(StandsLower())
        .padding(.bottom, 10)
    }
}

/// The place of a line that is in the hand. It is empty and lit, as an empty column is, and goes along among the others.
private struct Awaits: ViewModifier {
    let held: WorkList.Held
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let isEmpty = model.board.isInHand(held)
        content.opacity(isEmpty ? 0 : 1).background {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Brand.violet.opacity(0.16)).strokeBorder(Brand.violet.opacity(0.7), lineWidth: 1.5)
                .opacity(isEmpty ? 1 : 0)
        }
    }
}

/// While a folder is dragged and the others are folded, the list stands where its head is under the pointer.
private struct StandsLower: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let shift = model.board.shift
        content.padding(.top, shift?.top ?? 0).frame(minHeight: shift?.height, alignment: .top)
    }
}

/// The name of a folder. Folded, it shows who is in it.
private struct FolderHead: View {
    let folder: String, name: String
    let works: [String]
    let isOpen: Bool
    let unseen: Set<String>
    let open: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    /// As many as there is room for beside the name.
    private static let most = 4

    var body: some View {
        let board = model.board, showsPlus = isOver && isOpen && board.drag == nil
        ZStack(alignment: .trailing) {
            Button { if !board.wasDragged { board.toggle(folder) } } label: { line }
                .buttonStyle(PressStyle(scale: 0.98) { board.press(.folder(folder)) })
                .help(folder.isEmpty ? "Work that began without a folder" : folder)
                .accessibilityLabel("\(name), \(works.count) piece\(works.count == 1 ? "" : "s") of work")
                .accessibilityValue(isOpen ? "Open" : "Folded")
            if !isOpen {
                HStack(spacing: 4) {
                    ForEach(shown, id: \.self) { MiniWork(work: $0, isUnseen: unseen.contains($0), isSelected: $0 == open) }
                    if works.count > shown.count { Text("+\(works.count - shown.count)").font(.round(11, .semibold)).foregroundStyle(theme.text3).fixedSize() }
                }
                .padding(.trailing, 8)
                .transition(.opacity)
            }
            Button { board.begin(in: folder) } label: { LineSign("plus") }
                .buttonStyle(PressStyle(scale: 0.9))
                .help("New work here")
                .accessibilityLabel("New work in \(name)")
                .padding(.trailing, 7).padding(.top, 2)
                .opacity(showsPlus ? 1 : 0).scaleEffect(showsPlus ? 1 : 0.9, anchor: .trailing).allowsHitTesting(showsPlus)
        }
        .modifier(Awaits(held: .folder(folder)))
        .hovers($isOver)
        .contextMenu {
            Button("New Work Here…") { board.begin(in: folder) }
            Divider()
            Button(works.count == 1 ? "Archive" : "Archive All \(works.count)") { board.archive(works) }
        }
    }

    /// Those that have something to say come first, each in its place.
    private var shown: [String] {
        guard works.count > Self.most else { return works }
        let telling = works.filter { id in unseen.contains(id) || id == open || model.world.outline(id).map { $0.state.isWorking || $0.state.need != nil } ?? false }
        let few = Set((telling + works.filter { !telling.contains($0) }).prefix(Self.most - 1))
        return works.filter(few.contains)
    }

    private var line: some View {
        HStack(spacing: 6) {
            Text(name).font(.ui(12.5, .semibold)).foregroundStyle(isOpen ? theme.text2 : theme.text).lineLimit(1).truncationMode(.middle).turns(name)
            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(theme.text3)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .opacity(isOver ? 1 : 0)
            // The small button at the end, or those who are in it, have their room.
            Spacer(minLength: isOpen ? 26 : CGFloat(min(works.count, Self.most)) * 28)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.top, isOpen ? 2 : 0)
        .frame(height: isOpen ? 28 : 34)
        .contentShape(Rectangle())
    }
}

/// A small round button on a line of the list, for as long as the pointer is there.
private struct LineSign: View {
    let symbol: String
    @Environment(\.theme) private var theme

    init(_ symbol: String) { self.symbol = symbol }

    var body: some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text(.violet))
            .frame(width: 26, height: 26)
            .background(OnTop(shape: Circle()))
            .contentShape(Circle())
    }
}

/// The ground of what lies on a line of the list, so that nothing of the line shows through.
private struct OnTop<S: InsettableShape>: View {
    let shape: S
    @Environment(\.theme) private var theme

    var body: some View {
        shape.fill(theme.sky == .day ? Color.white : Color(hex: 0x262A42))
            .overlay(shape.strokeBorder(theme.ink.opacity(0.08), lineWidth: 1))
            .shadow(color: theme.shadow.opacity(theme.sky == .day ? 0.8 : 0.5), radius: 3, y: 1)
    }
}

/// A piece of work in a folded folder: its agent, and in what light it is. A click opens it.
private struct MiniWork: View {
    @Held private var work: Work?
    private let id: String, isUnseen: Bool, isSelected: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    init(work id: String, isUnseen: Bool, isSelected: Bool) {
        _work = Held { $0.world.outline(id) }
        (self.id, self.isUnseen, self.isSelected) = (id, isUnseen, isSelected)
    }

    var body: some View {
        if let work {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous), tint = work.tint(isUnseen: isUnseen)
            Button { withAnimation(Motion.quick) { model.open(id) } } label: {
                AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 13, isBare: true)
                    .frame(width: 24, height: 24)
                    .background {
                        shape.fill(theme.chosen)
                        if let tint { shape.fill(tint.color.opacity(0.48)) }
                    }
                    .overlay {
                        if isSelected { shape.strokeBorder(theme.text(.violet), lineWidth: 2) } else if let tint { shape.strokeBorder(tint.color.opacity(0.8), lineWidth: 1.5) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if work.state.isWorking { Circle().fill(Brand.green).frame(width: 7, height: 7).overlay(Circle().stroke(theme.base, lineWidth: 1.5)).offset(x: 2, y: -2) }
                    }
                    .opacity(work.state.isWorking || tint != nil || isSelected ? 1 : 0.62)
                    .scaleEffect(isOver ? 1.14 : 1)
            }
            .buttonStyle(PressStyle(scale: 0.9))
            .hovers($isOver)
            .help(work.title)
            .accessibilityLabel(work.title)
        }
    }
}

/// The row of a piece of work by its name, with all that a list tells of it as it is right now.
private struct NamedRow: View {
    @Held private var now: Work?
    @State private var last = LastKnown()
    private let id: String, isSelected: Bool, isUnseen: Bool, isBeside: Bool

    /// One that is gone folds away as it was.
    private final class LastKnown {
        private var work: Work?

        func or(_ now: Work?) -> Work? {
            work = now ?? work
            return work
        }
    }

    init(work id: String, isSelected: Bool, isUnseen: Bool, isBeside: Bool) {
        _now = Held { $0.world.outline(id) }
        (self.id, self.isSelected, self.isUnseen, self.isBeside) = (id, isSelected, isUnseen, isBeside)
    }

    var body: some View {
        if let work = last.or(now) { WorkRow(work: work, isSelected: isSelected, isUnseen: isUnseen, isBeside: isBeside) }
    }
}

extension Work {
    /// The light that its row lies in while it has something to tell: it waits, it is done and nobody saw that yet, or
    /// something went wrong.
    func tint(isUnseen: Bool) -> Light? {
        if state.need != nil { return .ember }
        guard isUnseen, state.isDone else { return nil }
        return wentWrong ? .flare : .green
    }
}

/// One piece of work in the list. It can be dragged to another place in its folder, or onto the page.
private struct WorkRow: View {
    let work: Work
    let isSelected: Bool, isUnseen: Bool, isBeside: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let board = model.board
        ZStack(alignment: .trailing) {
            Group {
                if model.renaming == Renaming(work: work.id, place: .list) {
                    // A field in a button would never get the keys.
                    look.transition(.uncovers)
                } else {
                    // It looks chosen as it is pressed. It is opened once it is let go of, since it may be dragged.
                    Button(action: open) { look }
                        .buttonStyle(PressStyle(scale: 0.98) { board.press(.work(work.id)) })
                        .transition(.identity)
                }
            }
            if showsActs { acts.padding(.trailing, 7).transition(.scale(scale: 0.88, anchor: .trailing).combined(with: .opacity)) }
        }
        .modifier(Awaits(held: .work(work.id)))
        .hovers($isOver)
        .contextMenu { WorkMenu(work: work, place: .list) }
        .help(work.elsewhere.map { "It \($0.isOver ? "was closed" : "is open") \($0.place)" } ?? "")
        .accessibilityLabel([work.title, model.agentName(for: work), work.line(model.clock), work.elsewhere?.place ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .reads(work, in: model)
    }

    private func open() {
        guard !model.board.wasDragged else { return }
        withAnimation(Motion.quick) { model.open(work.id) }
    }

    private var look: some View {
        WorkRowLook(
            work: work, isSelected: isSelected, isUnseen: isUnseen, isBeside: isBeside, isOver: isOver, clear: showsActs ? 29 + (canStand ? 30 : 0) + (hasBehind ? 30 : 0) : nil,
            hasLanded: model.board.landed == work.id
        )
    }

    private var showsActs: Bool { isOver && model.board.drag == nil && model.renaming?.work != work.id }
    private var hasBehind: Bool { !work.running.isEmpty || !work.broken.isEmpty }
    private var canStand: Bool { !isBeside && (model.workView == .beside || !isSelected) }

    /// What can be done with it at once, in the place of its mark. The box is at the same place in every row, so that one
    /// click after another clears the list.
    private var acts: some View {
        HStack(spacing: 4) {
            if hasBehind {
                Button {
                    model.open(work.id)
                    withAnimation(Motion.fold) { _ = model.behindShown.insert(work.id) }
                } label: { BehindMark(work: work).frame(width: 26, height: 26).background(OnTop(shape: Circle())).contentShape(Circle()) }
                    .help("Show what runs behind it")
                    .accessibilityLabel("Show what runs behind it")
            }
            if canStand {
                Button { model.board.stand(work.id) } label: { LineSign("rectangle.split.2x1") }
                    .help("Show it beside what you look at")
                    .accessibilityLabel("Open beside")
            }
            Button { model.board.archive([work.id]) } label: { LineSign("archivebox") }
                .help("Archive it. It is in History then.")
                .accessibilityLabel("Archive")
        }
        .buttonStyle(PressStyle(scale: 0.9))
    }
}

/// How a piece of work looks in a list: who, what, and how it's going, in the light of what it has to tell.
struct WorkRowLook: View {
    let work: Work
    var isSelected = false
    /// Whether it ended and nobody looked at it yet.
    var isUnseen = false
    /// Whether it stands on the page with others.
    var isBeside = false
    var isOver = false
    /// The room at the end that its buttons take, instead of its mark. Nil while there are none.
    var clear: CGFloat?
    var hasLanded = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let line = work.line(model.clock), tint = work.tint(isUnseen: isUnseen)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous), behind = work.behindLine != nil, hasMark = !work.state.isDone || work.wentWrong || behind
        HStack(spacing: 10) {
            AgentIcon(agent: work.agent, name: model.agentName(for: work))
            VStack(alignment: .leading, spacing: 1.5) {
                WorkTitle(work: work, place: .list, weight: tint != nil ? .bold : isSelected ? .semibold : .medium)
                HStack(spacing: 0) {
                    if let there = work.elsewhere {
                        AppSign(there: there, size: 9.5).foregroundStyle(theme.text3).padding(.trailing, 4)
                    }
                    Text(line).foregroundStyle(tint.map(theme.text) ?? theme.text3).turns("\(line)\(tint?.rawValue ?? "")", .swaps)
                }
                .font(.ui(11.5)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // No word is under a button.
            .padding(.trailing, clear.map { max(0, $0 - (hasMark ? 26 : 0)) } ?? 0)
            if hasMark {
                Group { if behind { BehindMark(work: work).transition(.opacity) } else { WorkMark(work: work).transition(.opacity) } }
                    .opacity(clear == nil ? 1 : 0).transition(.opacity)
            }
        }
        .animation(Motion.hover, value: clear)
        .animation(Motion.quick, value: "\(line)\(isUnseen)")
        .animation(Motion.quick, value: hasMark)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: 46)
        .background {
            ZStack {
                Lozenge(isOn: isSelected, isOver: isOver, radius: 13)
                if let tint {
                    if !isSelected { shape.fill(theme.lit) }
                    shape.fill(tint.color.opacity(tint == .ember ? 0.32 : 0.21))
                    shape.strokeBorder(tint.color.opacity(isSelected ? 0.78 : 0.46), lineWidth: isSelected ? 1.5 : 1)
                }
                shape.fill(Brand.violet.opacity(0.26)).opacity(hasLanded ? 1 : 0)
            }
            .animation(Motion.glide, value: tint)
        }
        .overlay(alignment: .leading) {
            Capsule().fill(theme.text(.violet)).frame(width: 3, height: 24).opacity(isBeside ? 1 : 0).offset(x: 1)
                .animation(Motion.quick, value: isBeside)
        }
        .contentShape(Rectangle())
    }
}

/// A copy of what the user drags.
struct HeldCopy: View {
    let held: WorkList.Held
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Group {
            switch held {
            case .work(let id): KeptOutline(id: id) { WorkRowLook(work: $0, isUnseen: model.unseen.contains(id)) }
            case .folder(let id):
                Text(model.board.sorted.folders.first { $0.id == id }?.name ?? "").font(.ui(12.5, .semibold)).lineLimit(1)
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            }
        }
        .background { shape.fill(theme.raised).shadow(color: theme.shadow.opacity(1.2), radius: 16, y: 10) }
        .overlay(shape.strokeBorder(theme.ink.opacity(0.1), lineWidth: 1))
        .padding(HandView.air)
    }
}

// MARK: The foot

/// The way to what isn't in the list. Over it stands for a few seconds what was archived just now, and a button that takes that back.
private struct SideFoot: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let board = model.board
        VStack(spacing: 4) {
            // It opens and closes by the same click. At once, letting go would undo what the press did.
            SideRow(symbol: "clock", title: "History", isOn: board.showsHistory, goesAtOnce: false) { board.showHistory(!board.showsHistory) }
                .help("What you archived, and what you did with your agents in other apps")
            UsageGlance()
        }
        .padding(.top, 6)
        .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.horizontal, 6) }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                if let told = board.told {
                    ArchivedCard(told: told).id(told.id)
                        .transition(.asymmetric(insertion: .offset(y: 26).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.16))))
                }
            }
        }
    }
}

private struct ArchivedCard: View {
    let told: WorkBoard.Told
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // It lies on the line that leads to the history, so it leads there as well.
            Button { model.board.showHistory() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(told.title).font(.ui(13, .semibold)).foregroundStyle(theme.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.trailing, 80).frame(minHeight: 28)
                    Text("Archived. \(told.works.count == 1 ? "It’s" : "They’re") in History now.").font(.ui(11.5)).foregroundStyle(theme.text2)
                }
                .padding(.init(top: 9, leading: 13, bottom: 11, trailing: 9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .help(told.title)
            Button { model.board.takeBack() } label: {
                HStack(spacing: 6) {
                    RunsOut(seconds: WorkBoard.Told.lasts, color: NSColor(theme.text(.violet))).frame(width: 13, height: 13)
                    Text("Undo").font(.ui(12.5, .semibold)).foregroundStyle(theme.text(.violet))
                }
                .padding(.leading, 9).padding(.trailing, 12)
                .frame(height: 28)
                .background(Capsule().fill(Brand.violet.opacity(0.18)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .fixedSize()
            .help("Put it back where it was")
            .padding(9)
        }
        .glass(.solid, radius: 18)
    }
}

/// How long something can still be done: a ring that runs out. Its layer does that alone, while the app has nothing to do.
private struct RunsOut: NSViewRepresentable {
    let seconds: TimeInterval
    let color: NSColor

    final class Ring: NSView {
        private let ground = CAShapeLayer(), line = CAShapeLayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for ring in [ground, line] {
                (ring.fillColor, ring.lineWidth) = (nil, 2.5)
                layer?.addSublayer(ring)
            }
            ground.opacity = 0.28
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code only") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            let ring = CGMutablePath()
            ring.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 1.25, startAngle: .pi / 2, endAngle: .pi * 2.5, clockwise: false)
            (ground.path, line.path) = (ring, ring)
        }

        func color(_ color: NSColor) { (ground.strokeColor, line.strokeColor) = (color.cgColor, color.cgColor) }

        func run(for seconds: TimeInterval) {
            let runs = CABasicAnimation(keyPath: "strokeEnd")
            (runs.fromValue, runs.toValue, runs.duration, runs.fillMode, runs.isRemovedOnCompletion) = (1, 0, seconds, .forwards, false)
            line.add(runs, forKey: "runs")
        }
    }

    func makeNSView(context: Context) -> Ring {
        let ring = Ring()
        ring.run(for: seconds)
        return ring
    }

    func updateNSView(_ ring: Ring, context: Context) { ring.color(color) }
}
