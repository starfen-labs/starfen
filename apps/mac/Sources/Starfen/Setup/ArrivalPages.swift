import AppKit
import StarfenKit
import SwiftUI

// What is on each of the first pages, between the question and the button that leads on.

// MARK: Who is here

/// The agents that Starfen can run, and how each stands on this computer.
struct AgentsPage: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        // What a ring means is said for as long as a click can change one.
        let hasTakers = arrival.agents.contains { $0.taker(in: model.world, isKnown: arrival.isKnown) != nil }
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 26) {
                ForEach(arrival.agents) { AgentColumn(agent: $0, isKnown: arrival.isKnown) }
            }
            Text("An agent with a ring takes work from \(model.world.personal.name).\nClick one to keep it to yourself.")
                .font(.ui(12.5)).lineSpacing(2).foregroundStyle(theme.text3).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(hasTakers ? 1 : 0)
                .animation(Motion.quick, value: hasTakers)
                .accessibilityHidden(!hasTakers)
        }
        .padding(.bottom, 18)
    }
}

extension Introduction.Found {
    /// The same agent as one that takes work, once it is found and ready for any.
    func taker(in world: World, isKnown: Bool) -> WorkingAgent? {
        isKnown && isInstalled && isSignedIn != false ? world.agent(id) : nil
    }
}

private struct AgentColumn: View {
    let agent: Introduction.Found
    let isKnown: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var taker: WorkingAgent? { agent.taker(in: model.world, isKnown: isKnown) }

    var body: some View {
        VStack(spacing: 0) {
            place
            Text(agent.name).font(.ui(16, .semibold)).tracking(-0.2).padding(.top, 20)
                .foregroundStyle(agent.isInstalled ? theme.text : theme.text2)
            ZStack(alignment: .top) {
                if !isKnown, agent.isInstalled {
                    Shimmer(text: "Looking…", font: .ui(12.5)).transition(.swaps)
                } else {
                    state.transition(.swaps)
                }
            }
            .frame(height: 62, alignment: .top)
            .padding(.top, 6)
        }
        .frame(width: 208)
        .animation(Motion.quick, value: isKnown)
        .animation(Motion.quick, value: agent)
        .animation(Motion.quick, value: taker?.canBeLed)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(agent.name)
    }

    /// Where its mark stands. Once it is ready, a click there says whether the Personal Agent may give it work.
    @ViewBuilder private var place: some View {
        let spot = Color.clear.frame(width: 88, height: 88).spot(agent.id, on: .agents)
        if let taker {
            let name = model.world.personal.name
            Button { model.perform(.setLed(agent: taker.id, !taker.canBeLed)) } label: {
                spot.contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(taker.canBeLed ? "Keep it to yourself" : "Let \(name) give it work")
            .accessibilityLabel("\(name) may give \(agent.name) work")
            .accessibilityValue(taker.canBeLed ? "On" : "Off")
        } else {
            spot
        }
    }

    private var state: some View {
        VStack(spacing: 9) {
            if !agent.isInstalled {
                Text("Not on \(model.home)").font(.ui(12.5)).foregroundStyle(theme.text3)
                if let site = agent.site {
                    Button { NSWorkspace.shared.open(site) } label: { Label("Get it", systemImage: "arrow.up.right").labelStyle(TrailingIcon()) }
                        .buttonStyle(.star(.plain, size: .small))
                }
            } else {
                HStack(spacing: 7) {
                    StatusDot(light: agent.isSignedIn == false ? .ember : .green, size: 6)
                    Text(words).font(.ui(12.5)).foregroundStyle(theme.text2).turns(words)
                }
                if agent.isSignedIn == false {
                    if !agent.signIn.isEmpty { CommandToCopy(command: agent.signIn).transition(.swaps) }
                } else if taker?.canBeLed == false {
                    Text("Only you give it work").font(.ui(12)).foregroundStyle(theme.text3).transition(.swaps)
                }
            }
        }
    }

    private var words: String {
        if agent.isSignedIn == false { return "Not signed in" }
        return agent.folders == 0 ? "Ready" : "Ready, with \(agent.folders) project\(agent.folders == 1 ? "" : "s")"
    }
}

/// What to type in a terminal. A click takes it along.
private struct CommandToCopy: View {
    let command: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isCopied = false
    @State private var isOver = false

    var body: some View {
        Button {
            model.pasteboard.clearContents()
            model.pasteboard.setString(command, forType: .string)
            isCopied = true
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                isCopied = false
            }
        } label: {
            HStack(spacing: 7) {
                Text(command).font(.code(11.5)).foregroundStyle(theme.text)
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc").font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isCopied ? theme.text(.green) : theme.text3)
                    .turns(isCopied, alignment: .center)
                    .frame(width: 12)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(theme.ink.opacity(isOver ? 0.14 : 0.09)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .hovers($isOver)
        .animation(Motion.quick, value: isCopied)
        .help("Type this in a terminal to sign in. A click copies it.")
        .accessibilityLabel(isCopied ? "Copied" : "Copy \(command)")
    }
}

// MARK: What it thinks with

/// Where the Personal Agent's models come from. Once there are some, who of them answers, and how it remembers.
/// If nobody said which one comes first, that is the only question then.
struct MindPage: View {
    @Environment(AppModel.self) private var model

    /// The row that is open. It has the sheet to itself, so nothing of it is cut off.
    private var open: String? { model.openThinking }

    var body: some View {
        @Bindable var model = model
        let personal = model.world.personal, canThink = personal.thinking.canThink, unpicked = personal.thinking.unpicked
        PageSheet {
            VStack(alignment: .leading, spacing: 0) {
                if canThink || unpicked != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if open == nil {
                            VStack(spacing: 0) {
                                LineRow(line: .strong, isFirst: true, isNew: true)
                                if canThink { LineRow(line: .fast, isNew: true).transition(.folds) }
                            }
                            .transition(.swaps)
                        }
                        if canThink, shows("memory"), let memory = personal.memory {
                            FoldRow(
                                symbol: "brain", title: "How it remembers", value: memory.present?.name ?? "", isFirst: open == "memory",
                                isOpen: $model.openThinking.isAt("memory")
                            ) {
                                WayCards(ways: memory.ways, picked: memory.way) { model.perform(.remember(way: $0)) }
                            }
                            .transition(.swaps)
                        }
                        if shows("add") {
                            FoldRow(symbol: "plus", title: "Add another provider", isFirst: open == "add", isOpen: $model.openThinking.isAt("add")) {
                                // Whoever is there already, so that a new one is seen to come in.
                                HStack(spacing: 7) {
                                    ForEach(personal.thinking.providers) { ProviderMark($0, size: 15).help($0.title).transition(.pops) }
                                }
                                .animation(Motion.glide, value: personal.thinking.providers.map(\.id))
                            } inside: {
                                AddProvider()
                            }
                            .transition(.swaps)
                        }
                    }
                    .transition(.swaps)
                } else {
                    AddProvider().padding(20).transition(.swaps)
                }
            }
            .animation(Motion.fold, value: canThink)
            .animation(Motion.fold, value: unpicked == nil)
            .animation(Motion.fold, value: open)
        }
        .asksForTheFirst(unpicked)
        .onDisappear { model.openThinking = nil }
    }

    private func shows(_ row: String) -> Bool { open == nil || open == row }
}

/// A sheet in the middle of the page, as tall as what is on it. If there isn't that much room, the rest scrolls inside.
private struct PageSheet<Content: View>: View {
    var wide: CGFloat = 600
    @ViewBuilder var content: Content

    var body: some View {
        NoTaller {
            ScrollView { content.frame(maxWidth: .infinity, alignment: .leading) }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
        }
        .frame(maxWidth: wide)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .glass(.sheet, radius: 22)
        .padding(.top, 20).padding(.bottom, 22)
    }
}

// MARK: What it may read

/// Everyone who knows something about the user, on its tile: one with a ring is read, and a click leaves it out. The line
/// under its name says what is read of it, and opens to each kind of that.
struct SourcesPage: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            if !arrival.isKnown {
                Shimmer(text: "Looking at what they know…").transition(.swaps)
            } else if arrival.knowing.isEmpty {
                Text("None of them knows anything about you yet.").font(.ui(13)).foregroundStyle(theme.text2).transition(.swaps)
            } else {
                VStack(spacing: 18) {
                    HStack(alignment: .top, spacing: 26) {
                        ForEach(arrival.knowing) { KnowingColumn(agent: $0, arrival: arrival) }
                    }
                    // The sheet with the kinds hangs over it for as long as that is open.
                    Text("Click one to leave it out.").font(.ui(12.5)).foregroundStyle(theme.text3)
                        .opacity(model.kindsOf == nil ? 1 : 0)
                }
                .transition(.swaps)
            }
        }
        // They stand above the middle, so that the sheet with the kinds has its room under them.
        .padding(.bottom, 100)
        .animation(Motion.fold, value: arrival.isKnown)
        .animation(Motion.fold, value: arrival.knowing.map(\.id))
        .onDisappear { (model.kindsOf, model.namedKind) = (nil, nil) }
    }
}

private struct KnowingColumn: View {
    let agent: Introduction.Found
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let isRead = arrival.isChosen(agent), words = arrival.reads(agent), isOpen = model.kindsOf == agent.id
        VStack(spacing: 0) {
            Button { model.arrival?.choose(agent, !isRead) } label: {
                Color.clear.frame(width: 88, height: 88).spot(agent.id, on: .sources)
                    .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(isRead ? "Leave it out" : "Read what it knows")
            .accessibilityLabel("Read what \(agent.name) knows")
            .accessibilityValue(isRead ? "On" : "Off")
            Text(agent.name).font(.ui(16, .semibold)).tracking(-0.2).padding(.top, 20)
                .foregroundStyle(isRead ? theme.text : theme.text2)
            Button { model.showKinds(of: agent.id) } label: {
                HStack(spacing: 6) {
                    Text(words).font(.ui(12.5)).foregroundStyle(theme.text2).turns(words, alignment: .center)
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(theme.text3)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(theme.ink.opacity(isOver || isOpen ? 0.08 : 0)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .hovers($isOver)
            .opensKinds(of: agent.id, now: model.kindsOf)
            .padding(.top, 3)
            .help("Choose what is read of it")
            .accessibilityLabel("What is read of \(agent.name)")
            .accessibilityValue(words)
        }
        .frame(width: 208)
        .animation(Motion.quick, value: isRead)
        .animation(Motion.quick, value: words)
    }
}

// MARK: It reads

/// The Personal Agent in the middle of those who know the user, and what it is at.
struct ReadingPage: View {
    let arrival: Arrival

    private var sources: [Introduction.Found] { arrival.agents.filter(arrival.isChosen) }

    var body: some View {
        VStack(spacing: 26) {
            ZStack {
                Color.clear.frame(width: 104, height: 104).spot(ArrivalCast.agent, on: .reading).offset(y: 44)
                ForEach(Array(sources.enumerated()), id: \.element.id) { index, agent in
                    let place = Self.place(index, of: sources.count)
                    Color.clear.frame(width: 60, height: 60).spot(agent.id, on: .reading).offset(x: place.x, y: place.y)
                }
            }
            .frame(width: 560, height: 260)
            ZStack {
                if !arrival.isOver {
                    Shimmer(text: words, font: .ui(14, .medium)).id(words).transition(.swaps)
                }
            }
            .frame(height: 20)
        }
        .padding(.bottom, 10)
    }

    /// On an arc over the one in the middle, evenly from left to right.
    private static func place(_ index: Int, of count: Int) -> CGPoint {
        let turn = count < 2 ? 0 : (Double(index) / Double(count - 1) - 0.5) * (count == 2 ? 1.9 : 2.3)
        return CGPoint(x: sin(turn) * 206, y: 44 - cos(turn) * 142)
    }

    private var words: String {
        if let thinker = arrival.thinker { return "\(thinker) thinks it over…" }
        let left = sources.filter { !arrival.read.contains($0.id) }.map(\.name)
        return left.isEmpty ? "Putting it together…" : "Reading what \(left.inWords) know\(left.count == 1 ? "s" : "")…"
    }
}

// MARK: Its computer

/// How large the Personal Agent's own computer gets. It is made once the user says so, while they go on.
struct ComputerPage: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        if let offer = model.world.machine.offer {
            VStack(spacing: 0) {
                PageSheet(wide: 540) {
                    ComputerChooser(offer: offer, size: Binding { arrival.size ?? offer.new } set: { model.arrival?.size = $0 })
                        .padding(.init(top: 14, leading: 18, bottom: 14, trailing: 18))
                }
                Text("Ready in a few minutes, while you go on. Later, \(model.world.personal.name) sets it up when it needs one. With no computer, it never does, and can’t browse or run programs itself.")
                    .font(.ui(12)).foregroundStyle(theme.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560)
                    .padding(.top, -10).padding(.bottom, 4)
            }
        }
    }
}

// MARK: Who the user is

/// What it found out, line by line, or the one thing that is left to ask for.
struct PortraitPage: View {
    let arrival: Arrival

    var body: some View {
        if arrival.isNameOnly { NameField(arrival: arrival) } else if !arrival.isNothingNew { Portrait(arrival: arrival) }
    }
}

private struct NameField: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @FocusState private var isWriting: Bool

    var body: some View {
        HintField("Your name", text: Binding { arrival.writing?.text ?? arrival.name ?? "" } set: { model.arrival?.type($0) })
            .font(.ui(22, .semibold)).tracking(-0.3)
            .multilineTextAlignment(.center)
            .focused($isWriting).takesKeys($isWriting)
            .onReturn { model.perform(.introduce(arrival.kept)) }
            .padding(.horizontal, 24)
            .frame(width: 360, height: 64)
            .typesAnywhere()
            .glass(.sheet, radius: 22)
            .padding(.bottom, 40)
            .accessibilityLabel("Your name")
    }
}

/// A click on a line is enough to change it.
private struct Portrait: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private static let titles: [(Introduction.Line.About, String)] = [
        (.name, "Your name"), (.you, "You"), (.work, "What you’re busy with"), (.ways, "How you like things"), (.also, "Also"),
    ]
    /// How wide the titles are, beside what they are the titles of.
    private static let side: CGFloat = 158

    var body: some View {
        PageSheet {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.titles, id: \.0) { about, title in
                    let lines = arrival.lines(about: about)
                    if !lines.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(title).font(.ui(12.5)).foregroundStyle(theme.text3).frame(width: Self.side, alignment: .leading)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(lines) { line in
                                    PortraitLine(line: line, writing: arrival.writing?.id == line.id ? arrival.writing?.text : nil)
                                        .transition(.arrives)
                                }
                            }
                        }
                        .transition(.arrives)
                    }
                }
                Group {
                    if arrival.isOver {
                        Button { withAnimation(Motion.fold) { model.arrival?.write(about: .also) } } label: {
                            Label("Add something", systemImage: "plus").font(.ui(13, .medium)).foregroundStyle(theme.text2)
                                .padding(.horizontal, 12).frame(height: 30).contentShape(Rectangle())
                        }
                        .buttonStyle(OpensStyle())
                    } else {
                        HStack(spacing: 9) {
                            LiveThought(size: 14)
                            Text("Still thinking…").font(.ui(13)).foregroundStyle(theme.text3)
                        }
                        .padding(.horizontal, 12).frame(height: 30)
                    }
                }
                .padding(.leading, Self.side)
                .transition(.swaps)
            }
            .animation(Motion.glide, value: Self.titles.flatMap { arrival.lines(about: $0.0) }.map(\.id))
            .animation(Motion.quick, value: arrival.isOver)
            .padding(.init(top: 14, leading: 22, bottom: 12, trailing: 12))
        }
    }
}

private struct PortraitLine: View {
    let line: Introduction.Line
    /// What the user wrote in it so far, while they do.
    let writing: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false
    @FocusState private var isWriting: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let writing {
                HintField(prompt, text: Binding { writing } set: { model.arrival?.type($0) }, axis: .vertical)
                    .focused($isWriting)
                    .task {
                        await $isWriting.take()
                        FieldDrops.putCaret(in: writing)
                    }
                    .onReturn { stop() }
                    .onKeyPress(.escape) {
                        guard !FieldDrops.isComposing else { return .ignored }
                        stop(keeps: false)
                        return .handled
                    }
                    .onChange(of: isWriting) { if !isWriting { stop() } }
            } else {
                Text(line.text.isEmpty ? prompt : line.text).foregroundStyle(line.text.isEmpty ? theme.text3 : theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if line.about != .name {
                    Button { withAnimation(Motion.fold) { model.arrival?.remove(line) } } label: {
                        Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(theme.text3)
                            .frame(width: 22, height: 18).contentShape(Rectangle().inset(by: -5))
                    }
                    .buttonStyle(PressStyle(scale: 0.88))
                    .opacity(isOver ? 1 : 0)
                    .help("Take it out")
                    .accessibilityLabel("Take out: \(line.text)")
                }
            }
        }
        .font(.ui(14.5))
        .lineSpacing(3)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(writing == nil ? theme.ink.opacity(isOver ? 0.06 : 0) : theme.well)
        }
        .contentShape(Rectangle())
        .onTapGesture { if writing == nil { withAnimation(Motion.quick) { model.arrival?.write(in: line) } } }
        .hovers($isOver)
        .pointerStyle(writing == nil ? .link : .horizontalText)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
    }

    private var prompt: String { line.about == .name ? "What people call you" : "In a few words" }

    private func stop(keeps: Bool = true) { withAnimation(Motion.fold) { model.arrival?.stopWriting(keeps: keeps) } }
}
