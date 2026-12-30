import StarfenKit
import SwiftUI

/// An agent waits for the user: whether it may, or which one. The same card whoever asks.
struct NeedCard: View {
    let need: Need
    let work: Work
    /// What the user decided about it, once they did.
    var decision: Decision?
    @Environment(AppModel.self) private var model

    var body: some View {
        switch need {
        case .approval(let approval):
            ApprovalCard(approval: approval, work: work, decision: decision).modifier(Called(work: decision == nil ? work.id : nil))
        case .question(let question):
            QuestionCard(question: question, decision: decision) { model.perform(.answer(work: work.id, question: question.id, text: $0)) }
                .modifier(Called(work: decision == nil ? work.id : nil))
        case .there:
            // Nobody can answer it here. The bar under the talk says where.
            EmptyView()
        }
    }
}

/// A ring of light runs out from the card that the user was led to.
private struct Called: ViewModifier {
    let work: String?
    @Held private var count: Int
    @State private var seen = 0
    @State private var share: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(work: String?) {
        self.work = work
        _count = Held { model in model.board.called.flatMap { $0.work == work ? $0.count : nil } ?? 0 }
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 18 + share * 12, style: .continuous).strokeBorder(Brand.ember, lineWidth: 3)
                    .padding(reduceMotion ? 0 : -share * 12).opacity(share < 1 ? 0.9 * (1 - share) : 0).allowsHitTesting(false)
            }
            .onChange(of: count, initial: true) {
                guard work != nil, count > seen else { return }
                seen = count
                share = 0
                withAnimation(.easeOut(duration: 1.1).delay(0.15)) { share = 1 }
            }
    }
}

/// Once the user answered one, the way to the next that waits.
struct NextNeed: View {
    let work: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let next = model.board.answered == work ? model.board.waiting(model.world.waiting).first { $0 != work } : nil
        ZStack {
            if let next, let title = model.world.outline(next)?.title {
                Button { model.board.call(next) } label: {
                    HStack(spacing: 7) {
                        StatusDot(light: .ember, size: 6)
                        Text("Next: \(title)").lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.ui(12.5, .semibold)).foregroundStyle(theme.text(.ember))
                    .padding(.horizontal, 13).frame(height: 30)
                    .glass(.control, radius: 15)
                    .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .help("Go to the next one that waits for you")
                .transition(.standsAbove)
            }
        }
        .animation(Motion.fold, value: next)
    }
}

/// A command or a path, as an agent names it. What doesn't fit in a line goes on in the next: nobody says yes to half of one.
struct CommandLine2: View {
    let text: String
    var folder: String = ""
    var size: CGFloat = 12
    @Environment(\.theme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                words
                if !folder.isEmpty { PathText(folder).fixedSize() }
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 5) {
                words.lineLimit(12).fixedSize(horizontal: false, vertical: true)
                if !folder.isEmpty { PathText(folder).padding(.leading, 16) }
            }
        }
        .font(.code(size))
        .padding(.horizontal, size > 12 ? 13 : 11)
        .padding(.vertical, size > 12 ? 10 : 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.well))
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("$").foregroundStyle(theme.text(.green))
            CodeLineText(text: text).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

extension Approval {
    /// What the agent wants to do, in a few words.
    var wish: String {
        switch type {
        case "execute": "run a command"
        case "edit": "change a file"
        case "create": "make a file"
        case "delete": "delete a file"
        case "read": "read a file"
        case "fetch": "open a page"
        default: "go on"
        }
    }

    /// The question in a few words, for the Island and for a notification.
    var asks: String {
        switch type {
        case "execute": "Run"
        case "edit": "Change"
        case "create": "Make"
        case "delete": "Delete"
        case "read": "Read"
        case "fetch": "Open"
        default: "Allow"
        }
    }
}

struct ApprovalCard: View {
    let approval: Approval
    let work: Work
    var decision: Decision?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isSnug) private var isSnug

    var body: some View {
        // It is what the agent says right now, so it has the shape of that. The light of what waits is its edge.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: isSnug ? 8 : 10) {
                AgentIcon(agent: work.agent, name: model.agentName(for: work), size: isSnug ? 26 : 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(model.agentName(for: work)) \(decision == nil ? "wants" : "wanted") to \(approval.wish)").font(.ui(isSnug ? 13 : 14, .semibold))
                    Text("You set it to \(work.permissions.title.prefix(1).lowercased() + work.permissions.title.dropFirst())")
                        .font(.ui(isSnug ? 11 : 11.5)).foregroundStyle(theme.text3)
                }
                .lineLimit(isSnug ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                Spacer(minLength: 0)
                if decision == nil { StatusDot(light: .ember, size: 7) }
            }
            CommandLine2(text: approval.about, folder: approval.folder, size: 13).padding(.top, 12)
            if showsReason, !approval.reason.isEmpty {
                Text("“\(approval.reason)”").font(.ui(13)).foregroundStyle(theme.text2).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let decision { DecidedFoot(decision: decision, allows: true).padding(.top, 10) } else { asks }
        }
        .padding(14)
        .frame(maxWidth: 520, alignment: .leading)
        .talkCard(in: BubbleShape(isLast: true, radius: 18), light: decision == nil ? .ember : nil)
    }

    /// That it waits, and the answers.
    @ViewBuilder private var asks: some View {
        HStack(spacing: 7) {
            Image(systemName: "clock").font(.system(size: 11))
            Text(waits)
        }
        .font(.ui(11.5))
        .foregroundStyle(theme.text3)
        .padding(.top, 12)
        ViewThatFits(in: .horizontal) {
            // Some things an agent may only be allowed once: then there is no "always" to offer.
            HStack(spacing: 8) {
                deny.buttonStyle(.star(size: .roomy, wide: true))
                if approval.canAlways { always.buttonStyle(.star(size: .roomy)).fixedSize() }
                allow.buttonStyle(.star(.ask, size: .roomy, wide: true))
            }
            .frame(minWidth: approval.canAlways ? 330 : 0)
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    deny.buttonStyle(.star(size: .roomy, wide: true))
                    allow.buttonStyle(.star(.ask, size: .roomy, wide: true))
                }
                if approval.canAlways { always.buttonStyle(.star(.quiet, size: .small, wide: true)) }
            }
        }
        .padding(.top, 10)
    }

    private var deny: some View {
        Button("Deny") { model.perform(.deny(work: work.id, need: approval.id)) }
    }

    private var always: some View {
        Button("Always in this folder") { model.perform(.allow(work: work.id, need: approval.id, always: true)) }
            .help("Don’t ask again for this in \(approval.folder.isEmpty ? work.folder : approval.folder)")
    }

    private var allow: some View {
        Button {
            model.perform(.allow(work: work.id, need: approval.id, always: false))
        } label: {
            HStack(spacing: 6) { Text("Allow"); DarkKbd("⌘↩") }
        }
    }

    /// Whether the agent's reason is still to be said: in the stream it stands right above.
    private var showsReason: Bool {
        !work.items.contains { item in
            if case .answer(let text) = item.kind { return text == approval.reason }
            return false
        }
    }

    /// Who goes on meanwhile, so that waiting doesn't feel like everything stopped.
    private var waits: String {
        let names = model.world.working.filter { $0.id != work.id }.map { model.agentName(for: $0) }
        // A name tells who goes on only if no two of them have it, and the one that waits doesn't either.
        let tells = Set(names).count == names.count && !names.contains(model.agentName(for: work))
        switch (names.count, tells) {
        case (0, _): return "It waits here."
        case (1, true): return "It waits here. \(names[0]) goes on."
        case (1, false): return "It waits here. The other work goes on."
        case (_, true): return "It waits here. \(names.dropLast().joined(separator: ", ")) and \(names.last ?? "") go on."
        default: return "It waits here. \(names.count) others go on."
        }
    }
}

/// A key on a bright button.
struct DarkKbd: View {
    let keys: String

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.round(10.5, .semibold))
            .foregroundStyle(Brand.onAurora.opacity(0.6))
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Brand.onAurora.opacity(0.14)))
            .fixedSize()
    }
}

/// An agent lets the user choose, whichever agent it is.
struct QuestionCard: View {
    let question: Question
    /// What the user chose, once they did.
    var decision: Decision?
    let answer: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var picked: Set<String> = []

    var body: some View {
        // It is what the agent says right now, so it has the shape of that, and is as wide as its words.
        NoWider(most: 520) { card.padding(14).talkCard(in: BubbleShape(isLast: true, radius: 18)) }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(rich(question.text, strong: theme.text, size: 14.5, weight: .bold))
                .font(.ui(14.5, .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 11)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { options(isRow: true) }
                VStack(alignment: .leading, spacing: 6) { options(isRow: false) }
            }
            if let decision {
                DecidedFoot(decision: decision).padding(.top, 10)
            } else if question.several || question.isAtComputer {
                HStack(spacing: 8) {
                    if question.isAtComputer { Button("Go to its computer", action: goThere).buttonStyle(.star(.ask, size: .regular)) }
                    if question.several {
                        Button(picked.isEmpty ? "Choose one or more" : "Choose \(picked.count)") {
                            answer(question.options.map(\.title).filter(picked.contains).joined(separator: Question.comma))
                        }
                        .buttonStyle(.star(.go, size: .regular))
                        .disabled(picked.isEmpty)
                        .opacity(picked.isEmpty ? 0.5 : 1)
                    }
                }
                .padding(.top, 11)
                .animation(Motion.quick, value: picked)
            }
        }
    }

    private func options(isRow: Bool) -> some View {
        ForEach(question.options) { option in
            OptionButton(option: option, look: look(of: option), isInRow: isRow) {
                guard question.several else {
                    picked = [option.title]
                    return answer(option.title)
                }
                if picked.remove(option.title) == nil { picked.insert(option.title) }
            }
        }
    }

    private func look(of option: Question.Option) -> OptionButton.Look {
        guard let decision else { return picked.contains(option.title) ? .picked : .open }
        if case .chose(let answers) = decision, answers.contains(option.title) { return .chosen }
        return .left
    }

    /// The user does there what the agent can't.
    private func goThere() {
        model.perform(.takeOver)
        (model.tab, model.fenView) = (.fen, .computer)
    }
}

/// One thing that can be answered: a chip to press, with a few words on what it means.
private struct OptionButton: View {
    /// Whether it can be pressed, or was, and once it is decided whether it is what the user chose.
    enum Look { case open, picked, chosen, left }

    let option: Question.Option
    let look: Look
    /// Beside the others it has one line. Under them it says all that it has to.
    var isInRow = true
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        switch look {
        case .open, .picked:
            Button(action: action) { face }
                .buttonStyle(PressStyle(scale: 0.97))
                .hovers($isOver)
                .accessibilityAddTraits(look == .picked ? .isSelected : [])
        case .chosen: face.accessibilityAddTraits(.isSelected)
        case .left: face.opacity(0.45)
        }
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        // Words that don't fit side by side make the options stand under each other.
        return VStack(alignment: .leading, spacing: 2) {
            Text(option.title).font(.ui(13, .semibold)).foregroundStyle(theme.text)
            if !option.detail.isEmpty {
                Text(option.detail).font(.ui(11.5)).foregroundStyle(theme.text3)
            }
        }
        .lineLimit(isInRow ? 1 : nil)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: isInRow, vertical: true)
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .frame(maxWidth: isInRow ? nil : .infinity, alignment: .leading)
        .background { shape.fill(ground).animation(Motion.quick, value: look) }
        .overlay { if look == .chosen { shape.strokeBorder(Light.green.color.opacity(0.45), lineWidth: 1) } }
        .contentShape(shape)
    }

    private var ground: Color {
        switch look {
        case .picked: Brand.violet.opacity(0.42)
        case .chosen: Light.green.color.opacity(0.2)
        case .open, .left: theme.ink.opacity(isOver ? 0.15 : 0.09)
        }
    }
}
