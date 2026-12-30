import StarfenKit
import SwiftUI

/// The first pages, over the sky: one question on each. Who is on them goes along from one to the next.
struct ArrivalView: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { space in
            // A window with more room than it needs keeps the questions a little above its middle.
            let more = max(0, space.size.height - 664)
            VStack(spacing: 0) {
                ArrivalHead(arrival: arrival)
                    .padding(.top, 50 + more * 0.3)
                ZStack {
                    Group {
                        switch arrival.page {
                        case .agents: AgentsPage(arrival: arrival)
                        case .mind: MindPage()
                        case .sources: SourcesPage(arrival: arrival)
                        case .reading: ReadingPage(arrival: arrival)
                        case .you: PortraitPage(arrival: arrival)
                        case .computer: ComputerPage(arrival: arrival)
                        }
                    }
                    .transition(.arrives)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                ArrivalFoot(arrival: arrival)
                    .padding(.bottom, 24 + more * 0.14)
            }
            .padding(.horizontal, 28)
            .frame(width: space.size.width, height: space.size.height)
        }
        .overlay(alignment: .top) { bar }
        // They are gone before the window is there, so nobody reads two things in one place.
        .opacity(arrival.isLeaving ? 0 : 1)
        .scaleEffect(arrival.isLeaving ? 1.03 : 1)
        .animation(.easeOut(duration: 0.2), value: arrival.isLeaving)
        .allowsHitTesting(!arrival.isLeaving)
    }

    /// Where the window's own bar is: the way back, or out of here for whoever only wants it to read again.
    private var bar: some View {
        HStack(spacing: 8) {
            LightsRoom()
            if arrival.before != nil {
                Button { withAnimation(Motion.glide) { goBack() } } label: { RoundSign(symbol: "chevron.left") }
                    .buttonStyle(PressStyle(scale: 0.9))
                    .help("Back")
                    .accessibilityLabel("Back")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            Spacer()
            if arrival.isAgain {
                Button(action: model.leaveArrival) { RoundSign(symbol: "xmark") }
                    .buttonStyle(PressStyle(scale: 0.9))
                    .keyboardShortcut(model.kindsOf == nil ? KeyboardShortcut.cancelAction : nil)
                    .help("Close (Esc)")
                    .accessibilityLabel("Close")
            }
        }
        .padding(.leading, 20).padding(.trailing, 14)
        .frame(height: 54)
    }

    private func goBack() {
        model.perform(.stopGettingToKnow)
        model.arrival?.goBack()
    }
}

extension AnyTransition {
    /// For a page that takes the place of the one before: that one goes up and out of the way first.
    static var arrives: AnyTransition {
        .asymmetric(
            insertion: .offset(y: 26).combined(with: .opacity).animation(Motion.glide.delay(0.15)),
            removal: .offset(y: -14).combined(with: .opacity).animation(.easeIn(duration: 0.15))
        )
    }
}

/// The question itself, and what there is to say about it. From the second one on, the Personal Agent asks.
private struct ArrivalHead: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var hasFace: Bool { [.mind, .sources, .you, .computer].contains(arrival.page) }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(width: 58, height: hasFace ? 58 : 0)
                .spot(ArrivalCast.agent, on: arrival.page, isThere: hasFace)
                .padding(.bottom, hasFace ? 12 : 16)
            ZStack(alignment: .top) {
                VStack(spacing: 8) {
                    Text(title).font(.ui(30, .bold)).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.7)
                        .contentTransition(.opacity)
                    if !words.isEmpty {
                        Text(words).font(.ui(14)).foregroundStyle(theme.text2)
                            .multilineTextAlignment(.center).lineSpacing(3.5)
                            .frame(maxWidth: 560)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                }
                .id(arrival.page)
                .transition(.arrives)
            }
        }
    }

    private var title: String {
        switch arrival.page {
        case .agents:
            let names = arrival.installed.map(\.name)
            if arrival.agents.isEmpty { return " " }
            if names.isEmpty { return "No agents here yet" }
            return names.count > 2 ? "Your agents are here already" : names.inWords + (names.count == 1 ? " is" : " are") + " here already"
        case .mind: return "Meet your Personal Agent"
        case .sources: return arrival.isAgain ? "Let it get to know you better" : "Let it get to know you"
        case .reading: return arrival.isOver ? "That didn’t work" : "Getting to know you"
        case .you:
            if arrival.isNameOnly { return "What should it call you?" }
            if arrival.isNothingNew { return "Nothing new" }
            return arrival.name.map { "Nice to meet you, \($0)" } ?? (arrival.isAgain ? "This is new" : "Nice to meet you")
        case .computer: return "A computer of its own"
        }
    }

    private var words: String {
        let thinking = model.world.personal.thinking
        switch arrival.page {
        case .agents:
            if arrival.agents.isEmpty { return " " }
            if arrival.installed.isEmpty { return "Starfen works with these. Once one of them is on \(model.home), it shows up by itself." }
            return "Starfen brings them together, just as you left them.\nUse them here, or from your other devices."
        case .mind:
            if thinking.canThink { return "It’s awake. You can change what it thinks with whenever you like, under Mind." }
            if let one = thinking.unpicked { return "\(one.title) is in. Pick the model that it should think with." }
            return "It looks after you, remembers what matters, and hands the hard work to the others. What should it think with?"
        case .sources: return "It reads what your agents know about you.\nYou see it before anything is kept."
        case .reading: return ""
        case .you:
            if arrival.isNameOnly { return "The rest it asks you by itself, when you talk." }
            if arrival.isNothingNew { return "It knew all of that about you already." }
            return "Did it get that right? Click a line to change it. It only keeps what you leave here."
        case .computer:
            return "\(model.world.personal.name) browses, runs programs and keeps files there. It sees nothing of \(model.home) but the folders you show it."
        }
    }
}

/// What the user can do about the question: one thing that leads on, and a way around it.
private struct ArrivalFoot: View {
    let arrival: Arrival
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private struct Choice {
        var title: String
        var isReady = true
        var go: () -> Void
    }

    private var canThink: Bool { model.world.personal.thinking.canThink }

    private func goOn() { withAnimation(Motion.glide) { model.arrival?.goOn() } }

    /// Whoever goes on is fine with the way it remembers, so nobody asks about that later.
    private func settle() {
        if let memory = model.world.personal.memory, !memory.isChosen { model.perform(.remember(way: memory.way)) }
        goOn()
    }

    private func read() {
        goOn()
        model.perform(.getToKnow(Array(arrival.chosen)))
    }

    /// How large its computer gets: what the user chose, or what is offered.
    private var size: ComputerSize? { arrival.size ?? model.world.machine.offer?.new }

    private var main: Choice? {
        switch arrival.page {
        case .agents: Choice(title: "Continue", isReady: !arrival.agents.isEmpty, go: goOn)
        case .mind: canThink ? Choice(title: "Continue", go: settle) : nil
        case .sources: Choice(title: "Get to know me", isReady: !arrival.chosen.isEmpty, go: read)
        case .reading: arrival.isOver ? Choice(title: "Try again") { withAnimation(Motion.glide) { model.arrival?.goBack() } } : nil
        case .you:
            if arrival.isNothingNew {
                Choice(title: "Good", go: model.leaveArrival)
            } else {
                Choice(title: arrival.isNameOnly ? "Say hello" : arrival.isAgain ? "Keep this" : "That’s me", isReady: arrival.isOver && !arrival.isKeeping && !(arrival.isAgain && arrival.kept.isEmpty)) {
                    model.perform(.introduce(arrival.kept))
                }
            }
        case .computer:
            // It is made behind the window, so the user is with the Personal Agent at once.
            Choice(title: "Set it up", isReady: size != nil) {
                if let size { model.perform(.makeComputer(size)) }
                model.leaveArrival()
            }
        }
    }

    /// Whoever would rather begin as a stranger, or later, isn't kept.
    private var other: Choice? {
        let alone = Choice(title: "I’ll tell it myself") { model.perform(.introduce([])) }
        switch arrival.page {
        case .agents: return nil
        case .mind: return canThink ? nil : Choice(title: "Later", go: model.arriveLater)
        case .sources: return arrival.isAgain ? nil : alone
        case .reading: return arrival.isOver && !arrival.isAgain ? alone : nil
        case .you:
            if arrival.isNothingNew { return nil }
            if arrival.isAgain { return Choice(title: "Keep nothing", go: model.leaveArrival) }
            return arrival.isNameOnly ? nil : Choice(title: "Start from zero", isReady: !arrival.isKeeping) { model.perform(.introduce([])) }
        case .computer:
            return Choice(title: "Later") {
                if let size { model.perform(.keepComputerSize(size)) }
                model.leaveArrival()
            }
        }
    }

    /// One more way around its computer: none at all. Then it has no tools for one, and never sets one up.
    private var without: Choice? {
        guard arrival.page == .computer else { return nil }
        return Choice(title: "No computer") {
            model.perform(.setTrust(scope: Scope.computer, .off))
            model.leaveArrival()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let problem = arrival.problem {
                Text(problem).font(.ui(12.5)).foregroundStyle(theme.text(.flare))
                    .multilineTextAlignment(.center).lineLimit(3)
                    .frame(maxWidth: 520)
                    .padding(.bottom, 12)
                    .transition(.unfolds)
            }
            Group {
                if let main {
                    Button(action: main.go) {
                        HStack(spacing: 8) {
                            if arrival.isKeeping { ProgressView().controlSize(.small).tint(Brand.onAurora) }
                            Text(main.title).contentTransition(.interpolate)
                        }
                        .frame(minWidth: 132)
                    }
                    .buttonStyle(.star(.go, size: .grand))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!main.isReady)
                    .opacity(main.isReady || arrival.isKeeping ? 1 : 0.4)
                    .animation(Motion.quick, value: [main.isReady, arrival.isKeeping])
                    .transition(.scale(scale: 0.86).combined(with: .opacity))
                } else {
                    Color.clear.frame(width: 1)
                }
            }
            .frame(height: 44)
            ZStack {
                if let other {
                    HStack(spacing: 4) {
                        Button(other.title, action: other.go)
                            .buttonStyle(.star(.quiet))
                            .disabled(!other.isReady)
                        if let without { Button(without.title, action: without.go).buttonStyle(.star(.quiet)) }
                    }
                    .id(other.title)
                    .transition(.swaps)
                }
            }
            .frame(height: 28)
            .padding(.top, 8)
            if !arrival.isAgain { StepDots(at: arrival.step.at, of: arrival.step.of).padding(.top, 14) }
        }
        .animation(Motion.fold, value: arrival.problem)
    }
}

/// Which question this is, among so many.
private struct StepDots: View {
    let at: Int
    let of: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<of, id: \.self) { step in
                Capsule().fill(theme.ink.opacity(step == at ? 0.85 : 0.24)).frame(width: step == at ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(at + 1) of \(of)")
    }
}
