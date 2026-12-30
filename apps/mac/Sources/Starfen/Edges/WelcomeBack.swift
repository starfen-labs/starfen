import AppKit
import StarfenKit
import SwiftUI

/// What the user comes back to: what was done, who waits, and what the Personal Agent noticed.
struct WelcomeBack: View {
    let catchup: Catchup
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// Work that ended while the user was away and still stands as done.
    private var done: [Work] { catchup.done.compactMap { model.world.work($0.id) }.filter(\.state.isDone) }
    /// Who waits now: what was answered meanwhile is gone from here.
    private var waiting: [Work] { model.world.waiting }

    var body: some View {
        // As the Personal Agent calls the user, which is what they asked to be called.
        let owner = model.world.personal.calls.isEmpty ? model.world.machine.owner : model.world.personal.calls
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(owner.isEmpty ? "Welcome back." : "Welcome back, \(owner).")
                    .font(.ui(30, .bold)).tracking(-0.9).lineLimit(1).minimumScaleFactor(0.7)
                Text("You were away \(Clock.span(catchup.away))").font(.ui(13)).foregroundStyle(theme.text3).lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    model.overlay = nil
                } label: {
                    CapsuleControl(square: true) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut(.cancelAction)
                .help("Close")
            }
            HStack(alignment: .top, spacing: 10) {
                if !done.isEmpty { doneCard.transition(.opacity) }
                if !waiting.isEmpty { waitingCard.transition(.opacity) }
                if let noticed = catchup.noticed { noticedCard(noticed) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: columns == 1 ? 380 : columns == 2 ? 560 : 720)
        .glass(.solid, radius: 26)
        .animation(Motion.fold, value: (waiting + done).map(\.id))
        .onChange(of: waiting.isEmpty && done.isEmpty && catchup.noticed == nil) { _, isEmpty in
            if isEmpty { model.overlay = nil }
        }
    }

    private var columns: Int {
        (done.isEmpty ? 0 : 1) + (waiting.isEmpty ? 0 : 1) + (catchup.noticed == nil ? 0 : 1)
    }

    private var doneCard: some View {
        let wrong = done.count(where: \.wentWrong)
        return Card(light: nil) {
            HStack(spacing: 6) {
                DoneMark(size: 14, wentWrong: wrong == done.count)
                Text([wrong < done.count ? "Done · \(done.count - wrong)" : "", wrong > 0 ? "Went wrong · \(wrong)" : ""].filter { !$0.isEmpty }.joined(separator: "   "))
            }
        } content: {
            // What went wrong is what the user has to look at.
            ForEach((done.filter(\.wentWrong) + done.filter { !$0.wentWrong }).prefix(4)) { work in
                Line(work: work) {
                    Text(work.items.reversed().lazy.compactMap { item -> String? in
                        if case .answer(let text) = item.kind { return text.brief }
                        return nil
                    }.first ?? work.title)
                    .foregroundStyle(work.wentWrong ? theme.text(.flare) : theme.text)
                }
            }
        } actions: {
            if let work = done.first {
                Button("Look at it") {
                    model.overlay = nil
                    model.open(work.id)
                }
                .buttonStyle(.star(size: .small))
            }
        }
    }

    private var waitingCard: some View {
        Card(light: .ember) {
            HStack(spacing: 6) {
                StatusDot(light: .ember)
                Text("Waits for you · \(waiting.count)").contentTransition(.numericText(value: Double(waiting.count)))
            }
        } content: {
            ForEach(waiting.prefix(3)) { work in
                Line(work: work) {
                    switch work.state.need {
                    case .question(let question): Text("\(Text("Asks: ").foregroundStyle(theme.text2))\(Text(question.text).fontWeight(.semibold))")
                    case .approval(let approval): Text(approval.wish)
                    case .there(let place, _): Text("\(work.title) · \(place)")
                    case nil: Text(work.title)
                    }
                }
            }
        } actions: {
            // The first one that waits is answered right here. The others are a click away.
            if let work = waiting.first {
                switch work.state.need {
                case .question(let question) where question.several:
                    Button("Choose") {
                        model.overlay = nil
                        model.open(work.id)
                    }
                    .buttonStyle(.star(size: .small))
                case .question(let question):
                    WeightedRow(spacing: 6) {
                        ForEach(question.options.prefix(3)) { option in
                            Button(option.title) { model.perform(.answer(work: work.id, question: question.id, text: option.title)) }
                                .buttonStyle(.star(size: .small, wide: true))
                        }
                    }
                case .approval(let approval):
                    WeightedRow(spacing: 6) {
                        Button("Deny") { model.perform(.deny(work: work.id, need: approval.id)) }
                            .buttonStyle(.star(size: .small, wide: true))
                        Button("Allow") { model.perform(.allow(work: work.id, need: approval.id, always: false)) }
                            .buttonStyle(.star(.ask, size: .small, wide: true))
                            .weight(1.3)
                    }
                case .there:
                    Button("Look at it") {
                        model.overlay = nil
                        model.open(work.id)
                    }
                    .buttonStyle(.star(size: .small))
                case nil:
                    EmptyView()
                }
            }
        }
        .turns(waiting.first?.state.need?.id)
    }

    private func noticedCard(_ said: Said) -> some View {
        let personal = model.world.personal
        return Card(light: .violet) {
            HStack(spacing: 6) {
                Orb(emoji: personal.emoji, size: 17)
                Text("\(personal.name) noticed")
            }
        } content: {
            if case .agent(let text, _, _) = said.kind {
                Text(rich(text, strong: theme.text, size: 13)).font(.ui(13)).lineSpacing(4).lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if said.asks {
                WeightedRow(spacing: 6) {
                    Button("Yes, do") {
                        model.perform(.tell("Yes."))
                        go(to: .fen)
                    }
                    .buttonStyle(.star(.violet, size: .small, wide: true))
                    .weight(1.3)
                    Button("Leave it") {
                        model.perform(.tell("Leave it."))
                        model.overlay = nil
                    }
                    .buttonStyle(.star(size: .small, wide: true))
                }
            } else {
                Button("Answer \(personal.name)…") { go(to: .fen) }
                    .buttonStyle(.star(size: .small))
            }
        }
    }

    private func go(to tab: Tab) {
        model.overlay = nil
        model.tab = tab
        model.fenView = .today
        model.focus = "fen"
    }

    /// One of the three cards: what it is, its lines, and what can be done from here.
    private struct Card<Label: View, Content: View, Actions: View>: View {
        let light: Light?
        @ViewBuilder let label: Label
        @ViewBuilder let content: Content
        @ViewBuilder let actions: Actions
        @Environment(\.theme) private var theme

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            VStack(alignment: .leading, spacing: 8) {
                label.font(.ui(11.5, .semibold)).foregroundStyle(theme.text3)
                VStack(alignment: .leading, spacing: 8) { content }
                Spacer(minLength: 6)
                actions
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 168, maxHeight: .infinity, alignment: .topLeading)
            .background(shape.fill(theme.ink.opacity(0.06)))
            .overlay(shape.strokeBorder(light.map { $0.color.opacity(0.55) } ?? theme.ink.opacity(0.1), lineWidth: light == nil ? 1 : 1.5))
        }
    }

    /// One piece of work in a card: who, and a line about it. A click opens it.
    private struct Line<Words: View>: View {
        let work: Work
        @ViewBuilder let words: Words
        @Environment(AppModel.self) private var model

        var body: some View {
            Button {
                model.overlay = nil
                model.open(work.id)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 22)
                    words.font(.ui(13)).lineSpacing(2).lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(work.title)")
        }
    }
}

/// Knows when the user leaves the Mac and when they come back to it.
@MainActor final class Presence {
    private let model: AppModel
    private var left: Date?
    /// Shorter than this is not being away: nothing is said about it.
    var least: TimeInterval = 10 * 60

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.leave(at: Date()) }
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.comeBack() }
            }
        }
        // Without sleep or a lock, a long time without a key or a move is being away as well.
        Stillness.shared.tell = { [weak self] idle in self?.look(idle) }
    }

    private func look(_ idle: TimeInterval) {
        if idle >= least {
            leave(at: Date().addingTimeInterval(-idle))
        } else if left != nil, idle < 30 {
            comeBack()
        }
    }

    private func leave(at time: Date) {
        if left == nil { left = time }
    }

    private func comeBack() {
        guard let left else { return }
        self.left = nil
        let away = Date().timeIntervalSince(left)
        guard away >= least else { return }
        welcome(after: away)
    }

    /// Shows what happened in the time away, if anything did, in the window as it stands.
    func welcome(after away: TimeInterval) {
        // The demo has a clock of its own: the time away is counted back from it.
        let catchup = Catchup(world: model.world, since: model.world.now.addingTimeInterval(-away))
        guard !catchup.isEmpty, model.overlay == nil || model.overlay == .welcome else { return }
        model.catchup = catchup
        model.overlay = .welcome
    }
}
