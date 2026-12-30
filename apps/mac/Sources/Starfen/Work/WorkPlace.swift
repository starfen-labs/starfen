import StarfenKit
import SwiftUI

/// Work: one piece alone, or several side by side.
struct WorkPlace: View {
    @Environment(AppModel.self) private var model

    private enum Front: Hashable {
        case work(String), beside, history, none
    }

    private var front: Front {
        guard !model.board.showsHistory else { return .history }
        guard let open = model.currentOutline?.id else { return .none }
        return model.board.isBeside ? .beside : .work(open)
    }

    /// The first ones of the list are the likeliest to be opened next, so they stand ready.
    private var next: [Front] {
        guard model.workView == .one else { return [] }
        let world = model.world, read = model.board.sorted.works.lazy.filter { world.outline($0)?.isSketch == false }
        // Whoever had several side by side goes back to them.
        return (model.board.standing.works.count > 1 ? [.beside] : []) + read.prefix(4).map { .work($0) }
    }

    var body: some View {
        // The last few that were open stay as they were left.
        KeptPages(front: front, ahead: next, keeps: 5, forgets: { $0 == .none }) { front in
            switch front {
            case .work(let id): KeptOutline(id: id) { WorkPage(work: $0) }
            case .beside: ColumnsPage()
            case .history: HistoryPage()
            case .none: EmptyWork()
            }
        }
        .background { TurnSheet() }
        .background(DropZone(zone: .page))
    }
}

/// A piece of work by its name, as it is right now, with all that was said and done in it.
struct KeptWork<Content: View>: View {
    @Held private var work: Work?
    private let content: (Work) -> Content

    init(id: String, @ViewBuilder content: @escaping (Work) -> Content) {
        _work = Held { $0.world.work(id) }
        self.content = content
    }

    var body: some View {
        if let work { content(work) }
    }
}

/// The same without what was said and done: that changes seldom, however much the agent has to say.
struct KeptOutline<Content: View>: View {
    @Held private var work: Work?
    private let content: (Work) -> Content

    init(id: String, @ViewBuilder content: @escaping (Work) -> Content) {
        _work = Held { $0.world.outline(id) }
        self.content = content
    }

    var body: some View {
        if let work { content(work) }
    }
}

/// One piece of work, by its outline. Its talk is the page. What it changed takes the page's place for a while, and what
/// runs behind it floats over it.
struct WorkPage: View {
    let work: Work
    @Environment(AppModel.self) private var model
    // Several of these are kept. Only the one in front follows the hand.
    @Held({ $0.workTab }) private var tab: WorkTab

    private enum Part: Hashable {
        case talk, changes
    }

    var body: some View {
        // Of a piece of work that isn't open, the talk waits: that is what it opens with.
        let isTalk = tab == .chat || model.currentOutline?.id != work.id
        let id = work.id
        VStack(spacing: 0) {
            WorkHead(work: work, isTalk: isTalk)
                .animation(Motion.fold, value: isTalk)
            // The talk stays behind, as far as it was read and with what was written in its box.
            KeptPages(front: isTalk ? .talk : .changes, among: [Part.talk, .changes], way: 28, keeps: 1, inMiddle: { $0 == .talk }, readies: { [model] part in
                guard part == .talk, let work = model.world.work(id) else { return }
                await MarkAhead.set(MarkAhead.texts(of: work.items, goesOn: work.state.isWorking, sky: model.sky), for: .work)
            }) { part in
                switch part {
                case .talk: KeptWork(id: id) { WorkChat(work: $0) }
                case .changes: KeptOutline(id: id) { work in WorkPanel { ChangesView(work: work) } }
                }
            }
        }
        .behindIsland(of: work)
    }
}

/// The head of a piece of work: its name, and at the end what else there is to see of it. What there isn't has no button.
private struct WorkHead: View {
    let work: Work
    let isTalk: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Held({ $0.board.behind }) private var behind: Int

    private var point: Checkpoint? { work.point(picked: model.rewindTo) }

    var body: some View {
        HStack(spacing: 11) {
            Group {
                if isTalk { name } else { changes }
            }
            .transition(.swaps)
            if work.elsewhere == nil {
                Button {
                    model.overlay = .session
                } label: {
                    CapsuleControl(square: true) { Image(systemName: "info").font(.system(size: 12.5, weight: .semibold)) }
                }
                .buttonStyle(PressStyle())
                .help("Its model, how hard it thinks, and how far it may go (⌘I)")
                .accessibilityLabel("How it goes on")
            }
        }
        .animation(Motion.fold, value: [work.running.isEmpty, work.broken.isEmpty, work.changes.isEmpty, behind == 0])
        .frame(height: 36)
        .padding(.horizontal, 24)
        .padding(.top, 5)
        .padding(.bottom, 9)
    }

    @ViewBuilder private var name: some View {
        if behind > 0 {
            Button { model.board.turn(to: .beside) } label: {
                CapsuleControl {
                    Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .bold))
                    Text("\(behind) columns")
                }
            }
            .buttonStyle(PressStyle())
            .fixedSize()
            .help("Back to all of them, side by side (⌥⌘2)")
            .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
        }
        AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 30)
        VStack(alignment: .leading, spacing: 2) {
            WorkTitle(work: work, place: .head, size: 15)
                .tracking(-0.2)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.startRenaming(work.id, in: .head) }
                .contextMenu { WorkMenu(work: work, place: .head) }
                .help(work.elsewhere == nil ? "Double-click to call it something else" : work.title)
            HStack(spacing: 5) {
                if let there = work.elsewhere {
                    AppSign(there: there, size: 10)
                    if let app = there.app { Text("\(app) ·") }
                }
                PathText(work.folder, size: 11.5)
            }
            .font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
        }
        .layoutPriority(1)
        Spacer(minLength: 12)
        if !work.changes.isEmpty {
            ChangesChip(changes: work.changes) { model.workTab = .changes }
                // Each piece of work has its own: what is new in one isn't in the next.
                .id(work.id)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
        IslandRoom(work: work, gap: 11)
    }

    @ViewBuilder private var changes: some View {
        Button {
            model.board.goBackToTalk()
        } label: {
            CapsuleControl {
                Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .bold))
                Text("Chat")
            }
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut(isCovered ? nil : .cancelAction)
        .help("Back to the talk (esc)")
        VStack(alignment: .leading, spacing: 2) {
            Text("Changes").font(.ui(15, .semibold)).tracking(-0.2)
            Text(about).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).help(about)
        }
        .layoutPriority(1)
        Spacer(minLength: 12)
        // Without a point there is nothing to put them back to: the user spoke too long ago to be in what was read.
        if !work.changes.isEmpty, point != nil, work.elsewhere == nil {
            Button(work.changes.count == 1 ? "Put it back" : "Put all \(work.changes.count) back") {
                model.perform(.putBack(work: work.id))
            }
            .buttonStyle(.star(size: .small))
            .fixedSize()
            .help("Take every file back to this point, and keep the conversation")
        }
    }

    private var isCovered: Bool { model.overlay != nil || model.folderAsk != nil }

    /// How many files are different, and since when.
    private var about: String {
        let count = work.changes.isEmpty ? "No file is different" : "\(work.changes.count) file\(work.changes.count == 1 ? "" : "s")"
        guard let point else { return count }
        return "\(count) · since \(point.title.hasPrefix("before ") ? String(point.title.dropFirst(7)) : "“\(point.title)”")"
    }
}

/// Leads to what a piece of work changed. It is there once there is something, with a green rim while that is new.
private struct ChangesChip: View {
    let changes: [FileChange]
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isNew = false

    /// What it all comes to: when this grows, something was changed just now.
    private var size: Int { changes.reduce(changes.count) { $0 + $1.added + $1.removed } }

    var body: some View {
        Button(action: action) {
            CapsuleControl {
                Text("Changes").foregroundStyle(theme.text)
                Text("\(changes.count)").foregroundStyle(theme.text3).monospacedDigit().contentTransition(.numericText())
            }
            .overlay(Capsule().strokeBorder(Brand.green.opacity(isNew ? 0.75 : 0), lineWidth: 1.5))
        }
        .buttonStyle(PressStyle())
        .fixedSize()
        .help("What it changed, line by line (⌘D)")
        .accessibilityLabel("Changes, \(changes.count) file\(changes.count == 1 ? "" : "s")")
        .animation(Motion.quick, value: changes.count)
        .animation(.easeInOut(duration: 0.5), value: isNew)
        .task(id: size) {
            guard isNew else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { isNew = false }
        }
        .onChange(of: size) { before, now in if now > before { isNew = true } }
    }
}

/// That something runs behind a piece of work, or that it ended with an error.
struct BehindMark: View {
    let work: Work

    var body: some View {
        ZStack {
            if work.broken.isEmpty {
                Equalizer().transition(.opacity)
            } else {
                StatusDot(light: .flare, size: 7)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .frame(width: 16, height: 16)
        .animation(Motion.fold, value: work.broken.isEmpty)
    }
}

/// What is looked at of a piece of work, beside the talk: one sheet of glass that has the page to itself.
struct WorkPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .glass(.sheet, radius: 18)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Has a piece of work read that only the list told of, once this was in sight for a moment. Only then is it known
    /// how it stands, and it is there as soon as it's opened.
    func reads(_ work: Work?, in model: AppModel) -> some View {
        task(id: work?.isSketch) {
            // What only rushes by isn't read.
            guard let work, work.isSketch, (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            model.turn(to: work)
        }
    }
}

/// The one sign at the end of a row: a green light while it works, an amber one when it waits for the
/// user, a tick when it is done, and a red mark when something went wrong.
struct WorkMark: View {
    let work: Work
    var size: CGFloat = 16
    @Environment(\.theme) private var theme

    private enum Sign { case ring, pulse, ember, tick, wrong, none }

    private var sign: Sign {
        switch work.state {
        case .working(_, let progress): progress == nil ? .pulse : .ring
        case .needsYou: .ember
        case .done: work.wentWrong ? .wrong : .tick
        case .idle: .none
        }
    }

    var body: some View {
        ZStack {
            switch sign {
            case .ring: ProgressRing(fraction: work.state.fraction ?? 0, light: .green, size: size * 0.9).transition(.opacity)
            case .pulse: PulseDot(light: .green).transition(.opacity)
            case .ember: StatusDot(light: .ember, size: 7).transition(.opacity)
            case .tick:
                Image(systemName: "checkmark").font(.system(size: size * 0.62, weight: .semibold)).foregroundStyle(theme.text3)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            case .wrong:
                Image(systemName: "exclamationmark").font(.system(size: size * 0.68, weight: .bold)).foregroundStyle(theme.text(.flare))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            case .none: EmptyView()
            }
        }
        .frame(width: size, height: size)
        .animation(Motion.fold, value: sign)
    }
}

extension WorkState {
    /// The state in a few words, for under a title.
    var line: String {
        switch self {
        case .working(let doing, _): doing
        case .needsYou(.approval): "Needs a yes"
        case .needsYou(.question(let question)): question.text
        case .needsYou(.there): "Waits for you"
        case .done(let summary): summary
        case .idle: "Nothing yet"
        }
    }
}

extension Work {
    /// The same for a list. One that is done, and has nothing more to say about it, says when that was.
    func line(_ clock: Clock) -> String {
        if let behindLine { return behindLine }
        guard case .done(let summary) = state, summary == "Done", let changedAt, changedAt != beganAt else { return state.line }
        return "Done \(clock.ago(changedAt))"
    }
}

/// Nothing to show: say how to begin, and where all is that was there.
struct EmptyWork: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Held({ $0.world.works.isEmpty }) private var isFirst: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(isFirst ? "No work yet" : "All done").font(.ui(24, .bold)).tracking(-0.5)
            Text(isFirst ? "Give a Working Agent something to do in one of your folders." : "What you archived is in History.")
                .font(.ui(13.5)).foregroundStyle(theme.text2)
            HStack(spacing: 8) {
                if !isFirst { Button("Show History") { model.board.showHistory() }.buttonStyle(.star(.plain, size: .large)) }
                Button("New work") { model.overlay = .newWork }.buttonStyle(.star(.go, size: .large))
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
