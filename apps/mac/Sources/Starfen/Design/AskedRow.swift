import StarfenKit
import SwiftUI

/// A card of a talk that asks something. Once the user decided, a small piece of glass is what stays of it. A click opens
/// that to the whole card again, and another one closes it.
struct AskedRow<Face: View, Card: View>: View {
    /// What tells it from the others in the talk: the card folds into its own small piece, and into no other.
    let id: String
    /// What stays of it, once it is decided.
    let settled: Settled?
    var place = Talk.Place()
    /// When it was decided. As with all that was said, that shows under the pointer.
    var time: String?
    @ViewBuilder var face: Face
    @ViewBuilder var card: Card
    @Environment(\.listHand) private var hand
    @State private var isOpen = false

    var body: some View {
        let isSmall = settled != nil && !isOpen
        ChatRow(place: place, time: time, isCard: true, low: isSmall ? 13 : 9) {
            ZStack { if settled == nil { face.transition(.opacity) } }.animation(.easeOut(duration: 0.15), value: settled == nil)
        } content: {
            ZStack(alignment: .topLeading) {
                if let settled, isSmall {
                    Button(action: turn) { SettledGlass(settled: settled) }
                        .buttonStyle(PressStyle(scale: 0.98))
                        .help("Click to see all of it")
                        .transition(.opensIntoNext)
                } else if settled != nil {
                    card.onTapGesture(perform: turn).help("Click to make it small again").transition(.foldsIntoNext)
                } else {
                    card.transition(.foldsIntoNext)
                }
            }
        }
        .environment(\.cardKey, id)
    }

    private func turn() {
        hand?.turns()
        isOpen.toggle()
    }
}

/// What a decided card comes to: what it asked, and what the user chose.
struct Settled: Equatable {
    enum Mark: Equatable { case agent(String, name: String), symbol(String) }

    var mark: Mark
    var words: String
    /// Whether the words are a command.
    var isCommand = false
    var choice: String
    /// Green for a yes and for what was chosen. A no has none, and neither has an answer that is said in the talk.
    var light: Light?
}

private struct SettledGlass: View {
    let settled: Settled
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let shape = BubbleShape(isLast: true, radius: 18)
        HStack(spacing: 9) {
            mark
            Group {
                if settled.isCommand { CodeLineText(text: settled.words).font(.code(12.5)) } else { Text(settled.words).font(.ui(13)) }
            }
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .truncationMode(settled.isCommand ? .middle : .tail)
            Pill(text: settled.choice, light: settled.light)
        }
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .frame(height: 40)
        .background { shape.fill(theme.ink.opacity(isOver ? 0.07 : 0)).animation(.easeOut(duration: 0.15), value: isOver) }
        .talkSettled(in: shape)
        .contentShape(shape)
        .onHover { isOver = $0 }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mark: some View {
        switch settled.mark {
        case .agent(let agent, let name): AgentIcon(agent: agent, name: name, size: 24)
        case .symbol(let symbol):
            Image(systemName: symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.text2)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.ink.opacity(0.08)))
        }
    }
}

/// What stands on a decided card where its buttons were.
struct DecidedFoot: View {
    let decision: Decision
    /// Whether it was about being allowed to do something. The Personal Agent also asks whether something is right.
    var allows = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: decision == .no ? "xmark" : decision == .undecided ? "minus" : "checkmark").font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(decision == .no ? theme.text(.flare) : theme.text2)
            Text(words)
        }
        .font(.ui(12))
        .foregroundStyle(theme.text3)
        .lineLimit(1)
        .frame(height: 20)
    }

    private var words: String {
        switch decision {
        case .yes(always: false): allows ? "You allowed this" : "You said yes"
        case .yes(always: true): allows ? "You always allow this" : "You said yes, for every time"
        case .no: allows ? "You denied this" : "You said no"
        case .undecided: "You didn’t decide"
        case .chose(let all): all.count > 1 ? "You chose these" : "You chose this"
        case .said: "You chose none of these"
        }
    }
}

extension Decision {
    fileprivate var light: Light? {
        switch self {
        case .yes, .chose: .green
        case .no, .undecided, .said: nil
        }
    }

    /// The user's choice in a word or two.
    func word(yes: String = "Allowed", always: String = "Always allowed", no: String = "Denied") -> String {
        switch self {
        case .yes(always: false): return yes
        case .yes(always: true): return always
        case .no: return no
        case .undecided: return "Not decided"
        case .chose(let answers):
            let all = answers.joined(separator: Question.comma)
            return answers.count > 1 && all.count > 40 ? "\(answers.count) chosen" : all.clipped(40)
        case .said: return "Something else"
        }
    }
}

extension Settled {
    /// What a Working Agent asked for.
    init(_ decided: Decided, agent: String, name: String) {
        self.init(mark: .agent(agent, name: name), words: "", choice: decided.decision.word(), light: decided.decision.light)
        switch decided.need {
        case .approval(let approval):
            isCommand = approval.type == "execute"
            words = isCommand || approval.asks == "Allow" ? approval.about : "\(approval.asks) \(approval.about)"
        case .question(let question): words = question.text.plain.firstLine
        case .there: break
        }
    }

    /// What the Personal Agent asked for. Nil for what still waits, and for work that it handed over.
    init?(_ handoff: Handoff) {
        guard handoff.isSettled, let decision = handoff.decision else { return nil }
        let done = switch handoff.skill?.deed {
        case .writes: "Written down"
        case .changes: "Changed"
        case .putsAway: "Put away"
        case nil: "Allowed"
        }
        self.init(
            mark: handoff.isWork ? .agent(handoff.agent, name: "") : .symbol(handoff.skill == nil ? "hand.raised" : "graduationcap"),
            words: handoff.skill.map { "The skill “\($0.name)”" } ?? handoff.title.firstLine,
            choice: decision.word(yes: done, no: "Not now"), light: decision.light
        )
    }

    /// What it let the user choose.
    init?(_ question: Question, _ decision: Decision?) {
        guard let decision else { return nil }
        self.init(mark: .symbol("questionmark.bubble"), words: question.text.plain.firstLine, choice: decision.word(), light: decision.light)
    }
}
