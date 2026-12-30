import StarfenKit
import SwiftUI

/// One plan: when it comes, what it is, and its switch. A click opens it, to read what it does then, and to change that.
struct PlanRow: View {
    let plan: Plan
    let isFirst: Bool
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button(action: toggle) {
                    HStack(spacing: 12) {
                        Text(plan.time).font(.round(14, .semibold)).monospacedDigit().foregroundStyle(theme.text2)
                            .contentTransition(.numericText())
                            .frame(width: 48, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.title).font(.ui(13.5, .medium)).foregroundStyle(theme.text).lineLimit(1)
                            let often = plan.isOn ? plan.often(model.clock) : "off · \(plan.often(model.clock))"
                            Text(often).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).turns(often)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.text3)
                            .rotationEffect(.degrees(isOpen ? -180 : 0))
                            .opacity(isOver || isOpen ? 1 : 0.45)
                    }
                    .frame(minHeight: 52)
                    .opacity(plan.isOn ? 1 : 0.55)
                }
                .buttonStyle(OpensStyle())
                .accessibilityValue(isOpen ? "Open" : "")
                Toggle2(isOn: Binding(get: { plan.isOn }, set: { model.perform(.setPlan(plan.id, isOn: $0)) }), light: .green)
                    .accessibilityLabel(plan.title)
            }
            if isOpen {
                PlanForm(plan: plan, clock: model.clock, close: toggle)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                    .transition(.unfolds)
            }
        }
        .padding(.horizontal, 16)
        .clipped()
        .overlay(alignment: .top) {
            if !isFirst { theme.edge.frame(height: 1) }
        }
        .animation(Motion.fold, value: plan)
        .onHover { over in withAnimation(Motion.quick) { isOver = over } }
    }
}

/// A plan, open: its name, what it does then, and when it comes. All of it changes in place, and counts once it's saved.
private struct PlanForm: View {
    let plan: Plan
    let clock: Clock
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var draft: PlanDraft
    /// How it was when it opened. What the server changes meanwhile isn't something that the user did.
    @State private var old: PlanDraft
    /// A day of the month that shows, if that isn't the one of the day it comes.
    @State private var month: Date?

    init(plan: Plan, clock: Clock, close: @escaping () -> Void) {
        self.plan = plan
        self.clock = clock
        self.close = close
        let draft = PlanDraft(plan, clock: clock)
        _draft = State(initialValue: draft)
        _old = State(initialValue: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if plan.canChange {
                line("Name") { field("Its name", text: $draft.title, lines: 1...1) }
                line("Does") { field("What it does then", text: $draft.task, lines: 2...8) }
                line("Comes") { comes }
            } else if !plan.task.isEmpty {
                Text(plan.task).font(.ui(12.5)).lineSpacing(2.5).foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            foot.padding(.top, 2)
        }
    }

    private func line(_ name: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).font(.ui(11.5, .medium)).foregroundStyle(theme.text3).frame(width: 48, alignment: .leading)
            content()
        }
    }

    private func field(_ prompt: String, text: Binding<String>, lines: ClosedRange<Int>) -> some View {
        HintField(prompt, text: text, axis: lines.upperBound > 1 ? .vertical : .horizontal)
            .font(.ui(12.5)).lineSpacing(2.5)
            .lineLimit(lines)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .typesAnywhere()
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.well))
            .accessibilityLabel(prompt)
    }

    // MARK: When it comes

    /// The days on the left, and the time of them on the right. It is as high for every way to come, so nothing jumps.
    private var comes: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Segments(selection: kind, options: kinds, height: 30).fixedSize()
                Text(words).font(.ui(12)).foregroundStyle(theme.text2).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .turns(words, .swaps)
                    .animation(Motion.quick, value: words)
            }
            // A second line of words has room in the gap, so nothing moves for it.
            .frame(height: 30, alignment: .top)
            if draft.kind == .cron {
                field("0 8 * * 1-5", text: $draft.cron, lines: 1...1).font(.code(12.5)).frame(width: 220)
                    .transition(.unfolds)
            } else {
                HStack(spacing: 0) {
                    ZStack {
                        switch draft.kind {
                        case .weekly: WeekDays(days: $draft.days).transition(.swaps)
                        case .monthly: MonthDates(day: $draft.day).transition(.swaps)
                        default: once.transition(.swaps)
                        }
                    }
                    .frame(width: 238, height: MonthDays<EmptyView>.height(cell: 28))
                    SkyClock(minute: minute, first: draft.first(clock)).frame(maxWidth: .infinity)
                }
                .transition(.unfolds)
            }
        }
    }

    private var once: some View {
        MonthDays(month: month ?? draft.date, chosen: draft.date, clock: clock, isOnlyAhead: true) { day, month in
            withAnimation(Motion.spring) {
                if day != draft.date { draft.come(on: day, clock) }
                self.month = month
            }
        } mark: { _, _ in EmptyView() }
    }

    private var kind: Binding<PlanDraft.Kind> {
        Binding { draft.kind } set: { kind in
            withAnimation(Motion.fold) {
                draft.come(kind, clock)
                month = nil
            }
        }
    }

    private var minute: Binding<Int> {
        Binding { clock.minute(draft.date) } set: { draft.date = clock.date(draft.date, at: $0) }
    }

    /// When it comes with what is chosen, or what is missing for that.
    private var words: String {
        if let words = draft.words(clock) { return words }
        return switch draft.kind {
        case .once: "That time is over."
        case .weekly: "Choose a day."
        default: ""
        }
    }

    private var kinds: [Segments<PlanDraft.Kind>.Option] {
        // Hardly anybody writes cron, so that is only offered to a plan that has it.
        let kinds: [PlanDraft.Kind] = old.kind == .cron ? PlanDraft.Kind.allCases : [.once, .weekly, .monthly]
        return kinds.map { kind in
            let title = switch kind {
            case .once: "Once"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            case .cron: "Custom"
            }
            return .init(value: kind, title: title)
        }
    }

    // MARK: What to do with it

    private var foot: some View {
        HStack(spacing: 8) {
            if let last = plan.last {
                Text("Last came \(clock.near(last))").font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !plan.isOwn {
                Button {
                    close()
                    model.perform(.removePlan(plan.id))
                } label: {
                    Text("Delete").foregroundStyle(theme.text(.flare))
                }
                .buttonStyle(.star(.quiet))
                .help("Take it off the plan")
            }
            if plan.canChange {
                let isChanged = draft.changes(since: old, clock: clock) != nil
                Button("Save") {
                    model.perform(.changePlan(plan.id, to: draft, since: old))
                    close()
                }
                .buttonStyle(.star(isChanged ? .violet : .plain))
                .disabled(!isChanged)
                .opacity(isChanged ? 1 : 0.5)
                .animation(Motion.quick, value: isChanged)
            }
        }
    }
}
