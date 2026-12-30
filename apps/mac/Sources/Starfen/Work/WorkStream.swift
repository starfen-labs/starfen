import StarfenKit
import SwiftUI

/// Where the thread of what goes on right now begins and ends: at its first line, and at the face it runs to.
struct ThreadEnds: Equatable {
    var top: Anchor<CGPoint>?
    var end: Anchor<CGPoint>?

    struct Key: PreferenceKey {
        static let defaultValue = ThreadEnds()

        static func reduce(value: inout ThreadEnds, nextValue: () -> ThreadEnds) {
            let next = nextValue()
            value.top = value.top ?? next.top
            value.end = next.end ?? value.end
        }
    }
}

/// One piece of work as a talk: what was asked, what the agent did, and what it said. The box to write in
/// floats over its end.
struct WorkChat: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isSnug) private var isSnug

    /// What the agent is at right now, as its light and a few words tell it. Nil when it rests.
    private var doing: Doing? {
        guard work.state.isWorking else { return nil }
        var said: String?
        if case .working(let words, _) = work.state, !words.isEmpty, words != "Working" { said = words }
        switch work.items.last?.kind {
        case .step(let step) where step.type == "ask":
            // Its card is there in a moment, and says it.
            return Doing(phase: .thinking, words: "Thinking", symbol: nil)
        case .step(let step) where step.isNow:
            return Doing(phase: Phase(step), words: step.telling, symbol: step.symbol)
        case .writing:
            return Doing(phase: .writing, words: "Writing", symbol: "pencil")
        case .answer:
            return Doing(phase: .talking, words: said ?? "Writing", symbol: nil)
        default:
            return Doing(phase: .thinking, words: said ?? "Thinking", symbol: nil)
        }
    }

    var body: some View {
        let doing = doing
        Paced(doing: doing) { shown in
            talk(doing: doing, look: shown ?? doing)
        }
    }

    /// The talk. What is in it follows the agent at once, and `look` is what its light tells of that.
    private func talk(doing: Doing?, look: Doing?) -> some View {
        let items = work.items, names = items.map(work.row)
        let places = Talk.places(items.map { (WorkLine.side(of: $0), nil) }, clock: model.clock)
        let phase = doing?.phase
        // Where what goes on now begins: after the last thing that anyone said.
        let liveFrom = phase == nil ? items.count : (items.lastIndex { WorkLine.side(of: $0) != .between }.map { $0 + 1 } ?? 0)
        // While it writes what it says, the words themselves show that it is at it.
        let hasBubble = phase != nil && phase != .talking
        let about = WorkLine.About(work: work.id, agent: work.agent, name: model.agentName(for: work), givenBy: work.givenBy, isWorking: work.state.isWorking)
        // What it thought and did on the way to its last words folds into a line, turn by turn.
        let goesOn = work.state.isWorking || work.state.need != nil
        let folds = Folds.find(in: items, goesOn: goesOn)
        return TalkPage(takes: work.id) { room in
        ScrollView {
            NoWider {
            VStack(alignment: .leading, spacing: 0) {
                // It is read from its end, a page at a time. Whoever comes near the beginning gets the page before.
                if work.hasEarlier { EarlierRow() }
                if work.isSketch, items.isEmpty {
                    ReadingSign().frame(maxWidth: .infinity).padding(.top, 30)
                } else if work.startedAfresh, !work.hasEarlier {
                    Afresh(keeps: "The old conversation stays in /resume")
                } else if !work.hasEarlier, let began = work.beganAt {
                    TimeMark(date: began, namesDay: true)
                }
                WorkLines(
                    items: items, names: names, places: places, folds: folds, results: Folds.results(in: items, goesOn: goesOn), about: about, wanted: work.wanted,
                    liveFrom: liveFrom, live: phase == nil ? nil : look?.phase, isTalking: phase == .talking, hasThread: hasBubble
                )
                if hasBubble, let look {
                    ChatRow(place: Talk.Place(isFirst: false, isLast: true)) {
                        AgentIcon(agent: work.agent, name: about.name, size: 28).clipShape(Circle()).halo(look.phase)
                    } content: {
                        WorkingBubble(phase: look.phase, words: look.words, symbol: look.symbol, progress: work.state.fraction)
                    }
                    .padding(.top, 2)
                    .anchorPreference(key: ThreadEnds.Key.self, value: .top) { ThreadEnds(end: $0) }
                    .transition(.opensIntoNext)
                    WorkingCaption(since: model.since[work.id], canStop: work.elsewhere == nil).transition(.leaves)
                }
            }
            .backgroundPreferenceValue(ThreadEnds.Key.self) { ends in
                GeometryReader { space in
                    // It stops above the face that it runs down to.
                    if let top = ends.top, let end = ends.end, let look {
                        LiveThread(phase: look.phase)
                            .frame(height: max(0, space[end].y + 8 - space[top].y))
                            .offset(y: space[top].y)
                    }
                }
            }
            }
            .padding(.horizontal, isSnug ? 14 : 24)
            .padding(.top, TalkFade.room)
            .padding(.bottom, room + 10)
            .column()
            .keepsEnd()
        }
        .scrollIndicators(.never)
        .environment(\.talk, .work)
        .staysAtEnd(said: model.spokenTo[work.id], earlier: Earlier(
            isThere: work.hasEarlier, isBeingRead: model.readingEarlier.contains(work.id), first: names.first
        ) { model.perform(.showEarlier(work: work.id)) }, afresh: work.startedAfresh && items.isEmpty ? work.id : nil, light: .green)
        // Each piece of work is read from its own end.
        .id(work.id)
        } box: {
            VStack(spacing: 8) {
                let work = work.outline
                if let there = work.elsewhere {
                    ElsewhereBar(work: work, there: there, isNarrow: isSnug).transition(.opacity)
                } else {
                    NextNeed(work: work.id)
                    SpentNote(work: work)
                    FolderNote(work: work)
                    WorkComposer(work: work).transition(.opacity)
                }
            }
            .animation(Motion.fold, value: work.elsewhere == nil)
            .animation(Motion.fold, value: work.folderAwaySince)
            .animation(Motion.fold, value: model.world.agent(work.agent)?.usage.spent(at: model.world.now)?.id)
        }
    }
}

/// The things in the talk of a piece of work. What a turn did on the way to its last words is out of sight once
/// it ended. While it goes on, only its newest things are in sight, and a line stands for those before.
private struct WorkLines: View {
    let items: [WorkItem]
    /// What each of them is called on the screen.
    let names: [String]
    let places: [Talk.Place]
    let folds: [Fold]
    /// What came of each turn that ended, by the place of its last thing.
    let results: [Int: [String]]
    let about: WorkLine.About
    let wanted: Set<String>
    /// What it did since anyone last spoke is part of what goes on now: light runs down its thread.
    let liveFrom: Int
    let live: Phase?
    let isTalking: Bool
    let hasThread: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.readsEnd) private var readsEnd
    @State private var tail = Tail()

    /// How much of the turn that goes on is out of sight. Whoever reads further up isn't robbed of it.
    private final class Tail {
        private var hidden: [String: Int] = [:]

        func hidden(_ fold: Fold, _ readsEnd: Bool) -> Int {
            let usual = fold.hidden(.newest)
            let known = readsEnd ? usual : min(usual, hidden[fold.id] ?? usual)
            hidden[fold.id] = known
            return known
        }
    }

    /// A thing in sight, or the first of those that a line stands for.
    private struct Row: Identifiable {
        let index: Int
        let id: String
    }

    private func hidden(_ fold: Fold) -> Int {
        let opening = model.opening(fold)
        return opening == .newest ? tail.hidden(fold, readsEnd) : fold.hidden(opening)
    }

    var body: some View {
        let hidden = folds.map(hidden)
        let begins = Dictionary(zip(folds.map(\.range.lowerBound), folds.indices), uniquingKeysWith: { first, _ in first })
        let away = zip(folds, hidden).reduce(into: IndexSet()) { $0.insert(integersIn: $1.0.range.prefix($1.1)) }
        let inSight = items.indices.filter { !away.contains($0) }
        let threadFrom = hasThread ? inSight.first { $0 >= liveFrom } : nil
        let rows = items.indices.filter { !away.contains($0) || begins[$0] != nil }.map { Row(index: $0, id: names[$0]) }
        // A row is told only what it shows, so that one new word doesn't have every row drawn again.
        RowsFromEnd(rows: rows, height: { items[$0.index].leastHeight + (results[$0.index] == nil ? 0 : Results.height) }) { row in
            let (index, item) = (row.index, items[row.index])
            if let at = begins[index] {
                let isOpen = hidden[at] == 0
                // With ⌥, all of them go the way of this one.
                FoldLine(fold: folds[at], isOpen: isOpen, among: folds.count) { all in
                    model.set(all ? folds : [folds[at]], open: !isOpen)
                } setAll: { model.set(folds, open: $0) }
                .equatable()
                .transition(.leaves)
            }
            if !away.contains(index) {
                let isLive = live != nil && index >= liveFrom
                WorkLine(
                    item: item, place: places[index], about: about, isWanted: wanted.contains(item.id),
                    isDecided: index + 1 < items.count && items[index + 1].answers(item.id), live: isLive ? live : nil,
                    // What it says while it is still at it is being written: its edge is alight.
                    isBeingWritten: isTalking && index == items.count - 1
                )
                .equatable()
                .anchorPreference(key: ThreadEnds.Key.self, value: .top) { index == threadFrom ? ThreadEnds(top: $0) : ThreadEnds() }
                .transition(item.need != nil ? .foldsIntoNext : .leaves)
            }
            // A turn that ended without a word is out of sight as a whole. What came of it still shows.
            if let paths = results[away.contains(index) ? begins[index].map { folds[$0].range.upperBound - 1 } ?? index : index] {
                Results(paths: paths).equatable().transition(.leaves)
            }
        }
    }
}

extension WorkItem {
    /// How high it is at least in the talk.
    fileprivate var leastHeight: CGFloat {
        switch kind {
        case .task(let text), .said(let text, _), .answer(let text): text.leastHeight
        default: 20
        }
    }
}

/// Said above the box of a piece of work whose agent has used up its plan for now: it can't go on until
/// that is back.
struct SpentNote: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        if let agent = model.world.agent(work.agent), let limit = agent.usage.spent(at: model.world.now) {
            Button {
                model.showUsage(in: work.id, of: agent.id)
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(Light.ember.color).frame(width: 6, height: 6)
                    Text(limit.spentWords).fontWeight(.semibold).foregroundStyle(theme.text)
                    if let back = limit.back(model.clock) { Text("· \(agent.name) is back \(back)") }
                    Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(theme.text3)
                }
                .font(.ui(12)).foregroundStyle(theme.text2).lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .glass(.control, radius: 14)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .help("See how much of the plan is left")
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}

extension WorkState {
    /// How far it is with what it set out to do, from 0 to 1, if it counts.
    var fraction: Double? {
        if case .working(_, let progress) = self { return progress?.fraction }
        return nil
    }
}

/// What stands where nothing of a piece of work was read yet.
struct ReadingSign: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Reading what it did…").font(.ui(12.5)).foregroundStyle(theme.text3)
        }
        .comesLate()
        .accessibilityElement(children: .combine)
    }
}

/// What stands at the beginning of a list while there is more before it: the page before is on its way.
struct EarlierRow: View {
    /// Most of the time it lies far above what is read. A sign that turned there would have the system put the whole window
    /// together anew, sixty times a second, for nothing.
    @State private var isSeen = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            ZStack { if isSeen { ProgressView().controlSize(.mini) } }.frame(width: 10, height: 10)
            Text("Reading further back…")
        }
        .font(.ui(12, .medium)).foregroundStyle(theme.text3)
        .comesLate(seen: isSeen)
        .frame(maxWidth: .infinity).frame(height: 30)
        .onScrollVisibilityChange(threshold: 0.01) { isSeen = $0 }
        .accessibilityElement(children: .combine)
    }
}

/// One thing in the talk of a piece of work.
struct WorkLine: View, Equatable {
    let item: WorkItem
    var place = Talk.Place()
    let about: About
    /// Whether it is a step that waits for a yes right now.
    var isWanted = false
    /// Whether what the user said to it stands right under it.
    var isDecided = false
    /// The light of what goes on, if this is part of it.
    var live: Phase?
    var isBeingWritten = false
    @Environment(\.theme) private var theme

    /// What a row has to know of the work it belongs to.
    struct About: Equatable {
        var work: String
        var agent: String
        var name: String
        var givenBy: Giver?
        var isWorking: Bool
    }

    static func == (one: WorkLine, other: WorkLine) -> Bool {
        one.item == other.item && one.place == other.place && one.about == other.about && one.isWanted == other.isWanted
            && one.isDecided == other.isDecided && one.live == other.live && one.isBeingWritten == other.isBeingWritten
    }

    /// Who a thing in the stream is from.
    static func side(of item: WorkItem) -> Talk.Side {
        switch item.kind {
        case .task, .said: .you
        case .answer: .them
        case .thought, .step, .writing, .need, .decided: .between
        }
    }

    var body: some View {
        switch item.kind {
        case .task(let text):
            if let giver = about.givenBy {
                GivenTask(giver: giver, text: text, place: place)
            } else {
                mine(text, note: nil)
            }
        case .said(let text, let whileWorking):
            mine(text, note: whileWorking ? "Heard while it worked" : nil)
        case .thought(let text):
            ThoughtLine(text: text, live: live)
        case .step(let step) where step.type == "ask" && (step.isNow || isWanted):
            // The card under it asks the same.
            EmptyView()
        case .step(let step):
            ActLine(step: step, live: live, isWanted: isWanted, isDecided: isDecided)
        case .answer(let text):
            ChatRow(place: place) {
                AgentIcon(agent: about.agent, name: about.name, size: 28).clipShape(Circle())
            } content: {
                ChatBubble(place: place, live: isBeingWritten ? .talking : nil, isRoomy: text.hasParts) {
                    MarkText(text: text, isBeingWritten: isBeingWritten)
                }
            }
        case .writing(let lines, let file):
            CodePeek(lines: lines, file: file, isWriting: about.isWorking)
                .padding(.vertical, 4)
                .railed(.none, live: live)
        case .need(.there): EmptyView()
        case .need, .decided: NeedRow(item: item, about: about)
        }
    }

    @ViewBuilder private func mine(_ text: String, note: String?) -> some View {
        ChatRow(isMine: true, place: place) {
            EmptyView()
        } content: {
            MineBubble(text: text, files: item.files, place: place)
        }
        if let note { ChatNote(text: note, isMine: true).padding(.top, 4) }
    }
}

/// What a piece of work needs of the user, in its talk, and what they decided. The agent asks, so it stands where the
/// agent speaks, without its face: the card names the agent itself.
private struct NeedRow: View {
    let item: WorkItem
    let about: WorkLine.About
    @Environment(AppModel.self) private var model

    private var decided: Decided? {
        if case .decided(let decided) = item.kind { return decided }
        return nil
    }

    var body: some View {
        let decided = decided
        // It belongs to the step above, so it stands nearer to that than to what comes next.
        AskedRow(id: item.id, settled: decided.map { Settled($0, agent: about.agent, name: about.name) }, place: Talk.Place(isFirst: false), time: decided?.at.map(model.clock.time)) {
            EmptyView()
        } card: {
            if let need = decided?.need ?? item.need { Card(need: need, work: about.work, decision: decided?.decision) }
        }
        .padding(.bottom, 6)
    }

    /// The card is told the work as it is right now.
    private struct Card: View {
        let need: Need
        let work: String
        let decision: Decision?
        @Environment(AppModel.self) private var model

        var body: some View {
            if let work = model.world.work(work) { NeedCard(need: need, work: work, decision: decision) }
        }
    }
}

/// Work that the Personal Agent gave, as what it asked in the user's name: every word that the other one
/// got, at the user's side, with the face of the one who asked.
struct GivenTask: View {
    let giver: Giver
    let text: String
    var place = Talk.Place()
    @Environment(AppModel.self) private var model
    @Environment(\.isSnug) private var isSnug

    var body: some View {
        ChatNote(text: giver.approvedAt.map { "\(giver.name) asked for you · you said yes at \(model.clock.time($0))" } ?? "\(giver.name) asked for you", isMine: true)
            .padding(.trailing, 36)
            .padding(.top, 12)
        HStack(alignment: .bottom, spacing: 8) {
            Spacer(minLength: isSnug ? 24 : 72)
            ChatBubble(isMine: false, place: Talk.Place(isFirst: true, isLast: false)) {
                MarkText(text: text)
            }
            Orb(emoji: giver.emoji, size: 26).frame(width: 28, height: 28)
        }
        .padding(.top, 4)
    }
}

/// The lines an agent writes right now.
struct CodePeek: View {
    let lines: [CodeLine]
    var file = ""
    var isWriting = true
    @Environment(\.theme) private var theme

    var body: some View {
        CodePage(
            lines: lines.map { CodePage.Line(number: $0.number, text: $0.text, kind: $0.isNew ? .added : .same) },
            file: file, size: 11, height: 19, isBeingWritten: isWriting
        )
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.well))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// How full the agent's context is, and how much of the plan is used.
struct Meters: View {
    let work: Work
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            if let context = work.context {
                Text("Context")
                bar(context, .green)
                Text("\(Int((context * 100).rounded()))%")
            }
        }
        .font(.ui(11))
        .foregroundStyle(theme.text3)
    }

    private func bar(_ fraction: Double, _ light: Light) -> some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.ink.opacity(0.12))
                Capsule().fill(light.color).frame(width: space.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 3)
    }
}

/// Where the user says more to a piece of work: while it works, that steers it. A slash opens its commands.
struct WorkComposer: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.isSnug) private var isSnug
    /// What is written so far. All that is written anywhere is kept in one place, so only the page in front follows it.
    @Held private var draft: String

    init(work: Work) {
        self.work = work
        let id = work.id
        _draft = Held { $0.drafts[id] ?? "" }
    }

    private func prompt(isShort: Bool) -> String {
        switch work.state {
        case .working: isShort ? "Say more while it works" : "Say more while it works, or type / for commands"
        case .needsYou: "Or tell it another way"
        case .done, .idle: isShort ? "Ask for more" : "Ask for more, or type / for commands"
        }
    }

    var body: some View {
        let text = Binding(get: { draft }, set: { model.drafts[work.id] = $0 })
        let hasChip = PermissionChip.isThere(for: work, of: model.world.agent(work.agent))
        let commands = model.commands(for: work)
        Composer(
            text: text, prompt: prompt(isShort: hasChip || isSnug), ours: commands.ours, agents: commands.agents,
            isWorking: work.state.isWorking, focusKey: work.id, isHere: { [isSnug, model] in isSnug == (model.workView == .beside) },
            send: { model.send($0, to: work.id) },
            stop: { model.perform(.stop(work: work.id)) },
            addFiles: { model.addFiles(to: work.id) },
            tail: { if hasChip { PermissionChip(work: work).transition(.scale(scale: 0.8).combined(with: .opacity)) } },
            mark: { AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 16, isBare: true) }
        )
        .animation(Motion.quick, value: hasChip)
    }
}
