import StarfenKit
import SwiftUI

/// The Personal Agent's place: the day with it, what it planned, its computer, and its mind. One of them is
/// on screen at a time, and the list at the left says which.
struct FenPlace: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        KeptPages(front: model.fenView, among: FenView.allCases, axis: .vertical, way: 14, ahead: [.today, .plans, .mind], inMiddle: { $0 != .computer }) { view in
            switch view {
            case .today: FenToday()
            case .plans: FenPlans()
            case .computer: FenComputer()
            case .mind: FenMind()
            }
        }
    }
}

/// The list at the left while the Personal Agent is in front: who it is, how it is, and its pages.
struct FenSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Held({ $0.world.personal }) private var personal: PersonalAgent
    @State private var isOverFace = false

    private var isComing: Bool { model.arrival?.isLeaving == true }

    /// How far its computer is, while it is made for the first time: that takes minutes, and the user is elsewhere.
    private var making: AnyView? {
        guard let computer = model.world.computer, computer.power == .preparing else { return nil }
        return AnyView(MakingMark(progress: computer.progress))
    }

    /// How it is right now, in a few words.
    private var mood: String {
        if !personal.isAwake {
            return personal.next.map { "Asleep · looks again \(model.clock.soon($0))" } ?? "Asleep"
        }
        // Nobody is with the user as long as nobody can think.
        if personal.thinking.needsModel { return "Needs a model" }
        switch personal.mood {
        case .thinking: return "Thinking…"
        case .working: return "At work…"
        case .talking: return "Writing…"
        case .waiting: return "Waits for you"
        case .asleep: return "Asleep"
        // While it has nothing else to do, it's as it says itself.
        default: return model.looks.feeling?.mood.title ?? "Awake · with you"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Whoever wants to talk with it goes up to it: its face leads to the talk from each of its pages.
            Button {
                withAnimation(Motion.quick) { model.openTalk() }
            } label: {
                HStack(spacing: 12) {
                    Orb(emoji: personal.emoji, size: 40, asleep: !personal.isAwake)
                        .scaleEffect(isOverFace ? 1.06 : 1)
                        // At the end of the first pages it comes here from them.
                        .spot(ArrivalCast.agent, on: nil, isThere: isComing)
                        .opacity(isComing ? 0 : 1)
                        .animation(nil, value: isComing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(personal.name).font(.ui(15, .semibold)).lineLimit(1)
                        Text(mood).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
                            .turns(mood, .swaps)
                            .animation(.easeOut(duration: 0.2), value: mood)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Lozenge(isOn: false, isOver: isOverFace, radius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .onHover { over in withAnimation(Motion.quick) { isOverFace = over } }
            .help("Talk with \(personal.name)")
            .accessibilityElement(children: .combine)
            .accessibilityHint("Goes to your talk")
            .padding(.bottom, 8)
            ForEach(FenView.allCases, id: \.self) { view in
                SideRow(symbol: view.symbol, title: view.title, isOn: model.fenView == view, aside: view == .computer ? making : nil) {
                    withAnimation(Motion.quick) { model.fenView = view }
                }
            }
        }
        .padding(.horizontal, 8)
    }
}

/// What a page says about itself at its top: its name, a line on what it is, and what can be done there.
struct PageHead<Trailing: View>: View {
    let title: String
    var about: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.ui(28, .bold)).tracking(-0.7).lineLimit(1)
                if let about { Text(about).font(.ui(13)).foregroundStyle(theme.text2).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.bottom, 22)
    }
}

extension PageHead where Trailing == EmptyView {
    init(title: String, about: String? = nil) {
        self.init(title: title, about: about) { EmptyView() }
    }
}

/// The day with it: only the talk, which never ends, and the box to write in.
struct FenToday: View {
    @Environment(\.pagePlace) private var place

    var body: some View {
        VStack(spacing: 0) {
            FenGreeting()
            TalkPage(takes: AppModel.fenBox) { FenTalk(room: $0) } box: { FenBox() }
        }
        // Its computer, while that is on: one click away from the talk. The page goes on beside what is seen of it.
        .overlay(alignment: .topTrailing) { ComputerDrop().padding(.top, 8).padding(.trailing, 16 + place.margin) }
    }
}

/// The day, and a word to whoever comes.
private struct FenGreeting: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Held({ $0.world.personal.calls }) private var asked: String

    var body: some View {
        let clock = model.clock, calls = asked.isEmpty ? model.world.machine.owner : asked
        VStack(alignment: .leading, spacing: 3) {
            Text(clock.day(clock.now)).font(.ui(12.5, .medium)).foregroundStyle(theme.text3)
            Text(calls.isEmpty ? "\(clock.greeting)." : "\(clock.greeting), \(calls).")
                .font(.ui(30, .bold)).tracking(-0.9).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .column()
    }
}

/// Where the user writes to the Personal Agent.
private struct FenBox: View {
    @Environment(AppModel.self) private var model
    @Held({ $0.world.personal }) private var personal: PersonalAgent
    @Held({ FenBox.hint(for: $0.world.personal) }) private var hint: String

    /// While it asks something, what is written here answers that.
    private static func hint(for personal: PersonalAgent) -> String {
        switch personal.thread.suffix(6).last(where: { $0.isCard && !$0.isSettled })?.kind {
        case .question: "Or answer in your own words"
        case .handoff(let handoff) where handoff.waits: "Or tell it another way"
        default: "Message \(personal.name), or type / for commands"
        }
    }

    var body: some View {
        @Bindable var model = model
        let commands = model.commands(for: nil)
        Composer(
            text: $model.fenDraft, prompt: hint,
            ours: commands.ours, agents: commands.agents, isWorking: [.thinking, .working, .talking].contains(personal.mood), focusKey: "fen",
            holds: { model.holdsForModel($0) },
            send: { model.send($0, to: nil) },
            stop: { model.perform(.stopTalk) },
            addFiles: { model.addFiles(to: nil) },
            talk: { model.heard = model.heard == nil ? "" : nil },
            tail: { EmptyView() },
            mark: { Orb(emoji: personal.emoji, size: 16) }
        )
    }
}

/// The talk with the Personal Agent.
private struct FenTalk: View {
    /// How much room the box takes at its end.
    let room: CGFloat
    @Environment(AppModel.self) private var model
    @Held({ $0.world.personal }) private var personal: PersonalAgent
    /// What was said, apart from the rest of the agent: it is another one with each word.
    @Held({ $0.world.personal.thread }) private var thread: [Said]
    /// How the talk was cut and ended when it was shown last. It only remembers: nothing is drawn again for it.
    @State private var seen = Seen()

    private final class Seen { var fresh = Talk.Fresh() }

    /// One line of the talk, and where it stands in it.
    private struct Line: Identifiable {
        let said: Said
        var place = Talk.Place()
        var id: String { said.id }
    }

    /// Whether the talk begins where the agent began afresh, with what came before off the screen.
    private var isCut: Bool { thread.last(where: \.isAfresh).map { $0.id != model.beforeShownFor } ?? false }

    private var lines: [Line] {
        // What came before today stands above the talk in a line of its own.
        let all = thread.filter { said in
            if case .summary(let text) = said.kind, text == personal.before { return false }
            return true
        }
        // Since it began afresh, the talk before is off the screen until someone asks for it.
        let shown = isCut ? Array(all[(all.lastIndex(where: \.isAfresh) ?? 0)...]) : all
        let sides: [(side: Talk.Side, time: Date?)] = shown.map { said in
            switch said.kind {
            case .user: (.you, said.time)
            case .agent: (.them, said.time)
            // When a card was decided tells nothing of when it came.
            case .handoff, .question: (said.isSettled ? .between : .them, nil)
            case .summary, .afresh: (.between, said.time)
            }
        }
        let places = Talk.places(sides, clock: model.clock)
        return zip(shown, places).map { Line(said: $0, place: $1) }
    }

    /// What it is at right now, as its light and a few words tell it. Nil when it rests.
    private var doing: Doing? {
        switch personal.mood {
        case .thinking:
            return Doing(phase: .thinking, words: model.waking ?? "Thinking", symbol: nil)
        case .working:
            // The tool that it uses says more than what it woke up for.
            if let step = model.talkStep {
                let phase = Phase(step)
                let isThere = step.isAtComputer && model.world.computer != nil
                return Doing(phase: phase == .thinking ? .running : phase, words: step.telling, symbol: step.symbol, isAtComputer: isThere)
            }
            return Doing(phase: .running, words: model.waking ?? "Using a tool", symbol: nil)
        case .talking:
            return Doing(phase: .talking, words: "Writing", symbol: nil)
        default:
            return nil
        }
    }

    var body: some View {
        let doing = doing
        Paced(doing: doing) { shown in
            talk(phase: doing?.phase, look: shown ?? doing)
        }
    }

    /// The talk. What is in it follows the agent at once, and `look` is what its light tells of that.
    private func talk(phase: Phase?, look: Doing?) -> some View {
        let lines = lines, isCut = isCut, last = lines.last?.id
        // Only a talk that begins afresh while it is shown is seen going. A mark that a page from further back brings comes
        // above what is there, and all of that stays.
        seen.fresh.see(cut: isCut ? lines.first?.id : nil, last: last) { id in lines.contains { $0.id == id } }
        let begun = seen.fresh.mark
        // While it writes what it says, the words themselves show that it is at it.
        let hasBubble = phase != nil && (phase != .talking || !(lines.last.map { isAgents($0.said) } ?? false))
        return ScrollView {
            NoWider {
            VStack(alignment: .leading, spacing: 0) {
                // The talk is read from its end, a page at a time. Near its beginning, the page before comes.
                if isCut {
                    // It begins where the agent began afresh.
                } else if personal.hasEarlier {
                    EarlierRow()
                } else if !personal.before.isEmpty {
                    Before(text: personal.before)
                }
                RowsFromEnd(rows: lines, height: { $0.said.leastHeight }) { line in
                    FenLine(
                        said: line.said, place: line.place, name: personal.name, emoji: personal.emoji,
                        // What it writes right now is the last thing it said, while it still writes.
                        isBeingWritten: phase == .talking && line.id == last, isLive: line.id == last && !hasBubble,
                        // Something came before it if it isn't the first thing known, or if there is more to read.
                        hidesBefore: line.said.isAfresh && isCut && (thread.first?.id != line.id || personal.hasEarlier)
                    )
                    .equatable()
                    .id(line.id)
                    .transition(line.said.isCard && !line.said.isSettled ? .foldsIntoNext : .leaves)
                }
                if !personal.wasRead {
                    // What would stand here now would be pushed away by what was said.
                } else if personal.thinking.needsModel, !hasBubble {
                    // A card that stands here is another one once the talk began afresh: all that was there goes, and it comes after.
                    NeedsModel(name: personal.name, emoji: personal.emoji, thinking: personal.thinking).id(begun).transition(.foldsIntoNext)
                } else if hasBubble, let look {
                    ChatRow(place: Talk.Place(isFirst: true, isLast: true)) {
                        Orb(emoji: personal.emoji, size: 28).halo(look.phase)
                    } content: {
                        DoingBubble(look: look)
                    }
                    .transition(.opensIntoNext)
                    WorkingCaption(since: model.since[AppModel.talk]).transition(.leaves)
                } else if personal.asksHowToRemember, let memory = personal.memory {
                    AsksHowToRemember(memory: memory, emoji: personal.emoji).id(begun).transition(.foldsIntoNext)
                }
            }
            }
            .padding(.horizontal, 24)
            .padding(.top, TalkFade.room)
            .padding(.bottom, room + 10)
            .column()
            .keepsEnd()
        }
        .scrollIndicators(.never)
        .environment(\.talk, .fen)
        .staysAtEnd(said: model.spokenTo[AppModel.talk], earlier: Earlier(
            isThere: personal.hasEarlier && !isCut, isBeingRead: model.readingEarlier.contains(AppModel.talk), first: lines.first?.id
        ) { model.perform(.showEarlierTalk) }, afresh: begun)
    }

    private func isAgents(_ said: Said) -> Bool {
        if case .agent = said.kind { return true }
        return false
    }
}

/// What it is at, in its bubble. While that is at its computer, a click on the bubble shows its screen.
private struct DoingBubble: View {
    let look: Doing
    @Environment(AppModel.self) private var model
    @State private var spot = WindowSpot()

    var body: some View {
        WorkingBubble(phase: look.phase, words: look.words, symbol: look.symbol, leads: look.isAtComputer)
            .located(by: spot)
            .onTapGesture { if look.isAtComputer { model.showScreen(from: spot.place) } }
            .pointerStyle(look.isAtComputer ? .link : nil)
            .help(look.isAtComputer ? "Look at its computer (⌘J)" : "")
            .accessibilityAddTraits(look.isAtComputer ? .isButton : [])
            .animation(Motion.quick, value: look.isAtComputer)
    }
}

extension Said {
    /// How high it is at least in the talk.
    fileprivate var leastHeight: CGFloat {
        switch kind {
        case .user(let text), .agent(let text, _, _): text.leastHeight
        default: 20
        }
    }
}

/// One thing in the talk with the Personal Agent. It is told all that it shows, so one new word has only its own line drawn again.
private struct FenLine: View, Equatable {
    let said: Said
    let place: Talk.Place
    let name: String
    let emoji: String
    var isBeingWritten = false
    /// Whether its face is the agent as it is now: that is so at the end of the talk alone.
    var isLive = false
    /// Where the agent began afresh: whether what came before is off the screen.
    var hidesBefore = false
    @Environment(AppModel.self) private var model

    static func == (one: FenLine, other: FenLine) -> Bool {
        one.said == other.said && one.place == other.place && one.name == other.name && one.emoji == other.emoji
            && one.isBeingWritten == other.isBeingWritten && one.isLive == other.isLive && one.hidesBefore == other.hidesBefore
    }

    var body: some View {
        // What belongs to one line hugs, as the lines do.
        VStack(alignment: .leading, spacing: 0) { parts }
    }

    @ViewBuilder private var parts: some View {
        let time = said.time.map(model.clock.time)
        // Where it began afresh tells its own time.
        if let above = place.above, !said.isAfresh { TimeMark(date: above, namesDay: place.namesDay) }
        switch said.kind {
        case .user(let text):
            ChatRow(isMine: true, place: place, time: time) {
                EmptyView()
            } content: {
                MineBubble(text: text, files: said.files, place: place)
            }
        case .agent(let text, let points, let wokeBy):
            if !wokeBy.isEmpty, place.isFirst {
                ChatNote(text: "\(name) · \(wokeBy)").padding(.top, 12)
            }
            // What it lists stands in a bubble of its own, under what it says.
            let hasPoints = !points.isEmpty
            ChatRow(place: Talk.Place(isFirst: place.isFirst && wokeBy.isEmpty, isLast: place.isLast && !hasPoints), time: hasPoints ? nil : time) {
                Orb(emoji: emoji, size: 28, isLive: isLive)
            } content: {
                ChatBubble(place: Talk.Place(isLast: place.isLast && !hasPoints), live: isBeingWritten ? .talking : nil, isRoomy: text.hasParts) {
                    MarkText(text: text, isBeingWritten: isBeingWritten)
                }
            }
            if hasPoints {
                ChatRow(place: Talk.Place(isFirst: false, isLast: place.isLast), time: time) {
                    Orb(emoji: emoji, size: 28, isLive: isLive)
                } content: {
                    ChatBubble(place: Talk.Place(isLast: place.isLast)) {
                        MarkText(text: points.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n"))
                    }
                }
            }
        case .handoff(let handoff):
            AskedRow(id: said.id, settled: Settled(handoff), place: place, time: time) {
                Orb(emoji: emoji, size: 28, isLive: isLive)
            } card: {
                HandoffCard(handoff: handoff)
            }
        case .question(let question, let decision):
            AskedRow(id: said.id, settled: Settled(question, decision), place: place, time: time) {
                Orb(emoji: emoji, size: 28, isLive: isLive)
            } card: {
                QuestionCard(question: question, decision: decision) { model.perform(.choose(question: question.id, text: $0)) }
            }
        case .summary(let text):
            SummedUp(text: text)
        case .afresh:
            Afresh(time: time, hidesBefore: hidesBefore) { model.beforeShownFor = said.id }
        }
    }
}

/// Where it began afresh, with an empty mind. What came before is off the screen, a press away.
struct Afresh: View {
    var time: String?
    /// Whether there is something before it that isn't shown.
    var hidesBefore = false
    /// What stays of the time before, in a few words.
    var keeps = ""
    var show: () -> Void = {}
    @Environment(\.theme) private var theme
    @Environment(\.listHand) private var hand

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                line
                HStack(spacing: 5) {
                    Text("Started afresh").fontWeight(.semibold).foregroundStyle(theme.text2)
                    if let time { Text(time) }
                }
                .fixedSize()
                line
            }
            if !keeps.isEmpty { Text(keeps) }
            if hidesBefore {
                Button {
                    hand?.unroll()
                    show()
                } label: {
                    Text("See what came before").fontWeight(.medium).foregroundStyle(theme.text(.glacier))
                        .padding(.horizontal, 8).frame(height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.97))
            }
        }
        .font(.ui(11.5))
        .foregroundStyle(theme.text3)
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
    }

    private var line: some View {
        theme.edge.frame(height: 1).frame(maxWidth: 90)
    }
}

extension AppModel {
    /// The user said something in the talk from here, so it is read from its end again.
    func spokeToTalk() { spoke(to: AppModel.talk) }
}

/// What was said before today, in a line above the talk. All of it can still be found.
private struct Before: View {
    let text: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            model.overlay = .search
        } label: {
            HStack(spacing: 6) {
                Text("Before today:").fontWeight(.medium)
                Text(text).foregroundStyle(theme.text2).lineLimit(1)
                Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold))
            }
            .font(.ui(11.5))
            .foregroundStyle(theme.text3)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("All of it can still be found")
    }
}

/// Where it summed up what came before. A few words stand in the line itself.
/// A summary of many lines shows its first three, and all of it when it is clicked.
private struct SummedUp: View {
    let text: String
    @State private var isOpen = false
    @Environment(\.theme) private var theme
    @Environment(\.listHand) private var hand

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(text)
            VStack(alignment: .leading, spacing: 7) {
                line("Summed up what came before")
                Text(text).font(.ui(11.5)).lineSpacing(2.5).foregroundStyle(theme.text3)
                    .lineLimit(isOpen ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                hand?.hold()
                isOpen.toggle()
            }
            .help(isOpen ? "Click to show less of it" : "Click to read all of it")
        }
        .padding(.top, 16)
    }

    private func line(_ words: String) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(theme.edge).frame(height: 1)
            Text(words).font(.ui(11.5)).foregroundStyle(theme.text3).fixedSize()
            Rectangle().fill(theme.edge).frame(height: 1)
        }
    }
}

/// All that a Working Agent gets from the Personal Agent, for the user to say yes to. Once they did, its
/// foot tells how the work is going, and leads there.
struct HandoffCard: View {
    let handoff: Handoff
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Held private var agent: WorkingAgent?
    @Held private var work: Work?

    init(handoff: Handoff) {
        self.handoff = handoff
        _agent = Held { $0.world.agent(handoff.agent) }
        _work = Held { $0.world.work(handoff.work) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if isWork {
                    AgentIcon(agent: handoff.agent, name: agent?.name ?? "", size: 30)
                } else {
                    // Its face is beside this already, so here is what it's about.
                    Image(systemName: handoff.skill == nil ? "hand.raised" : "graduationcap").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text2)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(0.08)))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(handoff.head(for: name)).font(.ui(13.5, .semibold)).lineLimit(1).turns(handoff.waits, .swaps)
                    if !about.isEmpty { Text(about).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).truncationMode(.middle).turns(handoff.waits, .swaps).help(about) }
                }
                Spacer(minLength: 0)
            }
            if let skill = handoff.skill, skill.deed != .changes {
                SkillWords(skill: skill, needs: handoff.note).padding(.top, 10)
            } else if !handoff.lines.isEmpty {
                ChangedWords(lines: handoff.lines).padding(.top, 10)
            } else if !handoff.task.isEmpty {
                MarkText(text: handoff.task).padding(.top, 10)
            }
            if handoff.asksWhere { whereItGoes.padding(.top, 12).transition(.folds) }
            theme.edge.frame(height: 1).padding(.top, 12).padding(.horizontal, -14)
            ZStack(alignment: .leading) {
                if handoff.waits { asks.transition(.swaps) } else if let decision = handoff.decision, handoff.isSettled { DecidedFoot(decision: decision) } else { goesOn.transition(.swaps) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.ui(11.5))
            .foregroundStyle(theme.text3)
            .frame(height: ButtonSize.small.height)
            .padding(.top, 9)
        }
        .animation(.easeOut(duration: 0.2), value: handoff.waits)
        .animation(.easeOut(duration: 0.2), value: work == nil)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: 440, alignment: .leading)
        .talkCard(in: BubbleShape(isLast: true, radius: 18))
        .accessibilityElement(children: .contain)
        .reads(work, in: model)
    }

    /// Where it goes if they say yes now: where the user wants it, or else where the Personal Agent does.
    private var place: String { model.handoffFolders[handoff.work] ?? handoff.folder }
    private var isClosed: Bool { handoff.asksWhere && !model.world.machine.takesWork(in: place) }

    /// The folder, on a line of its own. The user can choose another one before they say yes.
    private var whereItGoes: some View {
        VStack(alignment: .leading, spacing: 6) {
            FolderMenu(place: place, known: model.world.likelyFolders(with: handoff.folder)) { model.handoffFolders[handoff.work] = $0 } browse: {
                model.chooseFolder(prompt: "Work goes here", message: "Where \(name) works on this") { model.handoffFolders[handoff.work] = $0 }
            }
            if isClosed {
                Text("You haven’t opened this folder for work that \(model.world.personal.name) gives.")
                    .font(.ui(11.5)).foregroundStyle(theme.text(.ember)).fixedSize(horizontal: false, vertical: true)
                    .transition(.folds)
            }
        }
        .animation(Motion.fold, value: isClosed)
    }

    private func say(yes: Bool, always: Bool = false) {
        model.perform(.answerHandoff(work: handoff.work, yes: yes, always: always, folder: model.handoffFolders[handoff.work]))
    }

    private var asks: some View {
        HStack(spacing: 8) {
            StatusDot(light: .ember, size: 7)
            // Beside long buttons, the light alone says it.
            ViewThatFits(in: .horizontal) {
                Text("Waits for your yes").fixedSize()
                Color.clear.frame(width: 0, height: 1)
            }
            Spacer(minLength: 0)
            Button("Not now") { say(yes: false) }
                .buttonStyle(.star(.plain, size: .small))
            if handoff.canAlways {
                Button(isClosed ? "Always here" : "Always") { say(yes: true, always: true) }
                    .buttonStyle(.star(.plain, size: .small))
                    .help(always)
            }
            Button(handoff.yes) { say(yes: true) }
                .buttonStyle(.star(.go, size: .small))
        }
        .fixedSize(horizontal: false, vertical: true)
        .animation(Motion.quick, value: isClosed)
    }

    private var always: String {
        if isClosed { return "Yes, and from now on its work may go into this folder. You can take that back in Settings, under Agents." }
        return isWork
            ? "Yes, and from now on it hands work over by itself. You can take that back in Settings, under Agents."
            : "Yes, and it doesn’t ask for this again. You can take that back under Mind, in Limits."
    }

    private var goesOn: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold))
            Text(handoff.decision == nil ? done : "You said yes").lineLimit(1)
            Spacer(minLength: 8)
            // Right after the yes, there is nothing to look at yet.
            if let work {
                WorkMark(work: work, size: 14)
                Text(doing(work)).lineLimit(1)
                Button(work.state.isDone ? "Open" : "Watch") { model.open(handoff.work) }
                    .buttonStyle(.star(.plain, size: .small))
            }
        }
    }

    private var isWork: Bool { handoff.isWork }

    private var name: String { agent?.name ?? handoff.agent }

    /// Who gets it or what it is about, where it works, and how far it may go.
    private var about: String {
        if handoff.skill != nil { return "" }
        guard isWork else { return handoff.note }
        // Once it is there, the work itself knows best where it is and how far it may go.
        let habit = handoff.kind == .gives || !handoff.waits ? (work?.permissions ?? handoff.permissions).habit.lowercasedFirst : ""
        let folder = handoff.asksWhere ? "" : work?.folder ?? handoff.folder
        return [handoff.waits ? handoff.title : name, folder, habit].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var done: String {
        switch handoff.kind {
        case .gives: "Handed over"
        case .says: "Told"
        case .stops: "Stopped"
        }
    }

    private func doing(_ work: Work) -> String {
        if case .working(let doing, _) = work.state { return handoff.doing.isEmpty ? doing : handoff.doing }
        return work.state.line
    }
}

/// What there is to know before a skill is written down, or put away.
private struct SkillWords: View {
    let skill: SkillWish
    /// What needs it, if anything does.
    let needs: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if skill.deed == .putsAway {
                words([needs, "You can bring it back under Mind, in Skills."].filter { !$0.isEmpty }.joined(separator: " "))
            } else {
                if !skill.about.isEmpty { words(skill.about.ended) }
                WordsPage(text: skill.text)
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.ui(13)).lineSpacing(2.5).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
    }
}

/// One line of a form: what it is at the left, and its value or its switch at the right. The lines of a
/// form lie on one sheet, with a hair between them.
struct FormRow<Content: View>: View {
    var isFirst = false
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .overlay(alignment: .top) {
                if !isFirst { theme.edge.frame(height: 1) }
            }
    }
}
