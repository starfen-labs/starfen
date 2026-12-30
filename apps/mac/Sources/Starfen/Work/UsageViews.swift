import StarfenKit
import SwiftUI

extension Usage.Limit {
    /// The light of what is left: plenty, little, or almost nothing.
    var light: Light {
        switch level {
        case .fine: .green
        case .high: .ember
        case .full: .flare
        }
    }

    /// “62% left”, as a whole number that never says 0 while something is left.
    var leftWords: String {
        let whole = left > 0 && left < 1 ? 1 : Int(left.rounded())
        return "\(whole)%"
    }
}

/// What is left of a limit as a line that runs out from the right.
struct LeftBar: View {
    let limit: Usage.Limit?
    var height: CGFloat = 4
    @Environment(\.theme) private var theme

    var body: some View {
        let left = limit?.left ?? 0
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.ink.opacity(0.12))
                Capsule().fill(limit?.light.color ?? .clear)
                    .frame(width: max(left > 0 ? height : 0, space.size.width * left / 100))
            }
        }
        .frame(height: height)
        .animation(Motion.glide, value: left)
        .accessibilityElement()
        .accessibilityLabel(limit?.name ?? "")
        .accessibilityValue(limit.map { "\($0.leftWords) left" } ?? "")
    }
}

/// How much is left of every agent's plan, as one chip each at the end of the list of work. It is told by the
/// limit with the least left, and has a color only when that is little. A press shows the whole of it.
struct UsageGlance: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isResting) private var isResting
    @Held({ model in model.world.agents.filter(\.isOn).map { UsageChip.Told($0, in: model) } }) private var agents: [UsageChip.Told]

    var body: some View {
        if !agents.isEmpty {
            HStack(spacing: 6) {
                ForEach(agents) { UsageChip(told: $0).transition(.opacity) }
            }
            .animation(Motion.fold, value: agents.map(\.id))
            .task(id: isResting) {
                // Whoever comes back to the app finds numbers of now, and they stay so while somebody looks.
                guard !isResting else { return }
                model.refreshUsage(after: 5)
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
                    model.refreshUsage(after: 15)
                }
            }
        }
    }
}

private struct UsageChip: View {
    let told: Told
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isHovered = false

    /// All that it says. An agent at work changes something at every word, and hardly ever any of this.
    struct Told: Identifiable, Equatable {
        let id: String
        let name: String
        let left: String
        let light: Light?
        let isKnown: Bool
        let words: String

        init(_ agent: WorkingAgent, in model: AppModel) {
            let limit = agent.usage.tightest(at: model.world.now)
            let cost = model.paidWork(of: agent.id)?.cost
            let isAsking = model.askingUsage.contains(agent.id)
            (id, name) = (agent.id, agent.name)
            left = limit?.leftWords ?? cost.map(Money.words) ?? (isAsking ? "…" : "–")
            light = limit.flatMap { $0.level == .fine ? nil : $0.light }
            isKnown = limit != nil || cost != nil
            words = Self.words(agent, cost, isAsking, in: model)
        }

        /// The whole of it in words, for a pointer that rests there and for someone who listens.
        private static func words(_ agent: WorkingAgent, _ cost: Double?, _ isAsking: Bool, in model: AppModel) -> String {
            let plan = agent.usage.planName.isEmpty ? agent.name : "\(agent.name) · \(agent.usage.planName)"
            let limits = agent.usage.glance(at: model.world.now)
            guard !limits.isEmpty else {
                return "\(plan). " + (cost.map { "No limit, \(Money.words($0)) so far" } ?? (isAsking ? "Finding out what is left…" : "It tells of no limit"))
            }
            let lines = limits.map { limit in
                "\(limit.name): \(limit.leftWords) left" + (limit.back(model.clock).map { ", resets \($0)" } ?? "")
            }
            return ([plan] + lines).joined(separator: "\n")
        }
    }

    var body: some View {
        Button {
            model.showUsage(of: told.id)
        } label: {
            HStack(spacing: 5) {
                AgentIcon(agent: told.id, name: told.name, size: 16, isBare: true)
                Text(told.left)
                    .font(.ui(11.5, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(told.light.map(theme.text) ?? (told.isKnown ? theme.text : theme.text3))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.ink.opacity(isHovered ? 0.13 : 0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .hovers($isHovered)
        .help(told.words)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(told.words)
        .accessibilityAddTraits(.isButton)
        .animation(Motion.quick, value: told.left)
    }
}

/// Dollars, with as many cents as there are to say.
enum Money {
    static func words(_ dollars: Double) -> String {
        dollars > 0 && dollars < 0.01 ? "under $0.01" : String(format: "$%.2f", dollars)
    }
}

/// How much is left of every agent's plan, and what used it up, one agent at a time. Whoever it is about, the panel is as
/// large and each thing has its place in it: going on to the next one, only the numbers glide.
struct UsagePanel: View {
    static let size = CGSize(width: 372, height: 544)
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let agents = model.world.agents.filter(\.isOn)
        if let agent = model.usageAgent.flatMap({ model.world.agent($0) }) ?? agents.first {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Usage").font(.ui(17, .bold))
                    Spacer(minLength: 8)
                    Text(agent.usage.planName).font(.ui(12.5)).foregroundStyle(theme.text3).lineLimit(1)
                        .contentTransition(.opacity)
                }
                .padding(.trailing, 36)
                .frame(height: 26)
                if agents.count > 1 {
                    ViewThatFits(in: .horizontal) {
                        choice(agents, agent, hasNames: true)
                        choice(agents, agent, hasNames: false)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                }
                LimitPlaces(agent: agent).padding(.top, 20)
                HabitPlaces(agent: agent).padding(.top, 20)
                AskedLine(agent: agent).padding(.top, 10)
            }
            .padding(16)
            .frame(width: Self.size.width, height: Self.size.height)
            .overlay(alignment: .topTrailing) { ClosesPanel().padding(16) }
            .glass(.solid, radius: 22)
            .animation(Motion.glide, value: agent.id)
            .onExitCommand { model.overlay = nil }
        }
    }

    private func choice(_ agents: [WorkingAgent], _ agent: WorkingAgent, hasNames: Bool) -> some View {
        Segments(
            selection: Binding(get: { agent.id }, set: { model.showUsage(of: $0) }),
            options: agents.map { .init(value: $0.id, title: $0.name, icon: AnyView(AgentIcon(agent: $0.id, name: $0.name, size: 15, isBare: true)), hasTitle: hasNames || $0.id == agent.id) },
            height: 32
        )
        .fixedSize()
    }
}

/// The button that closes the panel it lies on. Escape does the same.
struct ClosesPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            model.overlay = nil
        } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.text2)
                .frame(width: 26, height: 26)
                .glass(.control, radius: 13, shadow: false)
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut(model.closesPanel)
        .accessibilityLabel("Close")
    }
}

/// The limits of an agent's plan, one under the other. There are always as many places, so what is below them stays where it
/// is when the numbers come in, and when they are another agent's.
struct LimitPlaces: View {
    let agent: WorkingAgent
    private static let places = 3, gap: CGFloat = 15
    @Environment(AppModel.self) private var model

    var body: some View {
        let limits = agent.usage.limits.map { $0.at(model.world.now) }
        let isAsking = model.askingUsage.contains(agent.id)
        ScrollView {
            VStack(spacing: Self.gap) {
                ForEach(0..<max(Self.places, limits.count), id: \.self) { place in
                    LimitLine(limit: limits.indices.contains(place) ? limits[place] : nil)
                }
            }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: LimitLine.height * CGFloat(Self.places) + Self.gap * CGFloat(Self.places - 1))
        .overlay {
            if limits.isEmpty {
                NothingTold(symbol: isAsking ? nil : agent.usage.cost > 0 || paid != nil ? "infinity" : "gauge.with.dots.needle.0percent", words: nothing(isAsking))
                    .id(isAsking)
                    .transition(.swaps)
            }
        }
        .animation(Motion.glide, value: limits)
        .animation(Motion.glide, value: isAsking)
    }

    private var paid: Work? { model.paidWork(of: agent.id) }

    /// What stands there when the agent told of no limit.
    private func nothing(_ isAsking: Bool) -> String {
        if isAsking { return "Asking \(agent.name)…" }
        if let problem = model.usageProblem[agent.id] { return problem }
        if let paid, let cost = paid.cost { return "No limit to run into: it pays as it goes. “\(paid.title)” cost \(Money.words(cost)) so far." }
        return "\(agent.name) tells of no limit."
    }
}

/// What used up the most of an agent's plan, in the last day or the last week. It takes the room that is left, and scrolls in it.
struct HabitPlaces: View {
    let agent: WorkingAgent
    @Environment(\.theme) private var theme
    @State private var showsWeek = false

    var body: some View {
        let usage = agent.usage
        let shown = showsWeek ? usage.week : usage.day
        let tells = !usage.day.isEmpty || !usage.week.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                GroupLabel("What used the most")
                Spacer(minLength: 4)
                Segments(selection: $showsWeek, options: [.init(value: false, title: "24 hours"), .init(value: true, title: "7 days")], height: 26)
                    .fixedSize()
                    .opacity(tells ? 1 : 0)
                    .disabled(!tells)
                    .accessibilityHidden(!tells)
            }
            .frame(height: 26)
            ZStack {
                if shown.isEmpty {
                    NothingTold(symbol: "chart.bar.xaxis", words: tells ? "Nothing stands out." : "\(agent.name) doesn’t tell what that was.")
                        .transition(.swaps)
                } else {
                    ScrollView {
                        VStack(spacing: 6) { ForEach(shown) { HabitRow(habit: $0).transition(.swaps) } }
                    }
                    .scrollIndicators(.never)
                    .scrollBounceBehavior(.basedOnSize)
                    .transition(.swaps)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .id("\(agent.id) \(showsWeek)")
            .transition(.swaps)
        }
        .frame(maxHeight: .infinity)
        .animation(Motion.glide, value: shown)
        .animation(Motion.glide, value: tells)
    }
}

private struct HabitRow: View {
    let habit: Usage.Habit
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(habit.advice).font(.ui(12.5)).fixedSize(horizontal: false, vertical: true)
                if !habit.detail.isEmpty {
                    Text(habit.detail).font(.ui(11)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Text("\(Int(habit.share.rounded()))%").font(.ui(12.5, .semibold)).monospacedDigit().fixedSize()
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
        .background(alignment: .leading) {
            // As much of the line is tinted as it had to do with the use.
            GeometryReader { space in
                Brand.violet.opacity(0.16).frame(width: max(20, space.size.width * habit.share / 100))
            }
        }
        .background(theme.ink.opacity(0.05))
        .clipShape(shape)
    }
}

/// What stands in the middle of a place that has nothing to show, and why. Without a symbol, something is on its way.
struct NothingTold: View {
    let symbol: String?
    let words: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(theme.text3)
            } else {
                LiveThought(size: 20)
            }
            Text(words).font(.ui(12.5)).lineSpacing(2).foregroundStyle(theme.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 250)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// When the agent was asked, and a way to ask it again. If it can't tell newer numbers, those of before stay, and it's said why.
struct AskedLine: View {
    let agent: WorkingAgent
    /// The conversation in which it is asked, if it's about one.
    var work: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        let isAsking = model.askingUsage.contains(agent.id)
        let asked = agent.usage.askedAt.map { "Asked \(model.clock.ago($0))" } ?? (agent.usage.limits.isEmpty ? "Not asked yet" : "As it last told")
        let problem = agent.usage.limits.isEmpty ? nil : model.usageProblem[agent.id]
        VStack(alignment: .leading, spacing: 4) {
            if let problem {
                Text(problem).font(.ui(11.5)).foregroundStyle(theme.text(.ember)).fixedSize(horizontal: false, vertical: true)
                    .turns(problem).transition(.swaps)
            }
            Button {
                model.askUsage(of: agent.id, in: work ?? model.currentOutline.flatMap { $0.agent == agent.id ? $0.id : nil })
            } label: {
                HStack(spacing: 6) {
                    Text(isAsking ? "Asking…" : asked).monospacedDigit().contentTransition(.opacity)
                    Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .bold))
                        .rotationEffect(.degrees(isAsking ? 360 : 0))
                        .animation(isAsking ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: isAsking)
                }
                .font(.ui(11.5)).foregroundStyle(isOver ? theme.text2 : theme.text3)
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(isAsking)
            .hovers($isOver)
            .help("Ask again")
            .accessibilityLabel("\(asked). Ask again")
        }
        .animation(Motion.quick, value: isAsking)
        .animation(Motion.fold, value: problem)
    }
}

/// One limit in full: its name, what is left of it, and when it starts over. Without one, its place is there and empty.
struct LimitLine: View {
    static let height: CGFloat = 47
    let limit: Usage.Limit?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(limit?.name ?? " ").font(.ui(12.5, .medium)).lineLimit(1).contentTransition(.opacity)
                Spacer(minLength: 6)
                Text(limit.map { "\($0.leftWords) left" } ?? " ").font(.ui(12.5, .semibold)).monospacedDigit()
                    .foregroundStyle(limit.map { $0.level == .fine ? theme.text : theme.text($0.light) } ?? theme.text)
                    .contentTransition(.numericText())
            }
            LeftBar(limit: limit, height: 5)
            Text(limit.map(words) ?? " ").font(.ui(11)).monospacedDigit().foregroundStyle(theme.text3).lineLimit(1).contentTransition(.opacity)
        }
        .frame(height: Self.height)
        .opacity(limit == nil ? 0 : 1)
        .accessibilityHidden(limit == nil)
    }

    private func words(_ limit: Usage.Limit) -> String {
        limit.resets(model.clock) ?? (limit.used == 0 ? "Nothing of it is used" : "\(Int(limit.used.rounded()))% used")
    }
}
