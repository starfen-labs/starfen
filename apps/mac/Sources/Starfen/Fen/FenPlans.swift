import StarfenKit
import SwiftUI

/// What it planned: a calendar of the days it wakes up by itself, the day that is picked, and every plan.
struct FenPlans: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isInFront) private var isInFront
    /// The day that is picked, and a day of the month that shows. Without them, it is today.
    @State private var picked: Date?
    @State private var shown: Date?
    /// The plan that is open, to read or change it.
    @State private var open: String?

    var body: some View {
        let personal = model.world.personal
        let clock = model.clock
        let day = picked ?? clock.now
        // The days that are in sight: when the plans come in them, the server works out.
        let time = MonthSheet.time(of: shown ?? day, clock)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageHead(title: "Plans", about: "What \(personal.name) does by itself, and when.") {
                    Button {
                        model.fenDraft = "Remind me "
                        withAnimation(Motion.quick) { model.openTalk() }
                    } label: {
                        Label("New plan", systemImage: "plus")
                    }
                    .buttonStyle(.star(.plain))
                    .help("Tell it what to do, and when. It plans that itself.")
                }
                HStack(alignment: .top, spacing: 14) {
                    MonthSheet(month: shown ?? day, picked: day, personal: personal, clock: clock) { day, month in
                        withAnimation(Motion.spring) {
                            picked = day
                            shown = month
                        }
                    }
                    .frame(width: 300)
                    DaySheet(day: day, things: personal.planned(on: day, clock: clock), clock: clock)
                        .frame(maxWidth: .infinity)
                        .frame(height: MonthSheet.height)
                }
                GroupLabel("Everything it plans").padding(.top, 26).padding(.bottom, 8).padding(.horizontal, 4)
                if personal.plans.isEmpty {
                    Text("Nothing is planned. Say “Remind me of my tea at four” and it is.")
                        .font(.ui(13)).foregroundStyle(theme.text3)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glass(.sheet, radius: 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(personal.plans) { plan in
                            PlanRow(plan: plan, isFirst: plan.id == personal.plans.first?.id, isOpen: open == plan.id) {
                                withAnimation(Motion.fold) { open = open == plan.id ? nil : plan.id }
                            }
                            .comesIntoSight(open == plan.id)
                            .transition(.folds)
                        }
                    }
                    .glass(.sheet, radius: 16)
                }
                if let next = personal.next {
                    let words = "It sleeps when you leave, and looks again \(clock.then(next))."
                    Text(words).font(.ui(11.5)).foregroundStyle(theme.text3)
                        .turns(words)
                        .animation(Motion.quick, value: words)
                        .padding(.top, 10).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 24)
            .column()
        }
        .scrollIndicators(.never)
        .fadesAtTop()
        .animation(Motion.fold, value: personal.plans.map(\.id))
        .task(id: isInFront ? time : nil) {
            // Only while somebody looks at them: the server works out when the plans come.
            model.calendarShows = isInFront ? time : nil
            if isInFront, let time { model.perform(.lookAhead(time)) }
        }
        .onDisappear { model.calendarShows = nil }
    }
}

/// A month as a sheet of days. Under each number are marks for what that day has: green for what is still to come.
private struct MonthSheet: View {
    /// A day of the month that shows, and the day that is picked.
    let month: Date
    let picked: Date
    let personal: PersonalAgent
    let clock: Clock
    /// Picks a day, and says which month to show with it.
    let pick: (_ day: Date, _ month: Date) -> Void
    @Environment(\.theme) private var theme

    /// How high the sheet is, whatever month it shows.
    static let height = MonthDays<EmptyView>.height(cell: cell.height) + 22
    private static let cell = CGSize(width: 276 / 7, height: 38)

    /// The six weeks that show, as far as they are still to come.
    static func time(of month: Date, _ clock: Clock) -> DateInterval? {
        let days = clock.weeks(of: month, from: Calendar.autoupdatingCurrent.firstWeekday)
        guard let first = days.first, let last = days.last, let end = clock.calendar.date(byAdding: .day, value: 1, to: last) else { return nil }
        let start = max(first, clock.calendar.startOfDay(for: clock.now))
        return start < end ? DateInterval(start: start, end: end) : nil
    }

    var body: some View {
        MonthDays(month: month, chosen: picked, clock: clock, cell: Self.cell, under: 9, choose: pick) { day, isInMonth in
            let marks = personal.marks(on: day, clock: clock)
            HStack(spacing: 2.5) {
                ForEach(0..<min(3, marks.past + marks.coming), id: \.self) { index in
                    Circle().fill(index < min(3, marks.coming) ? Brand.green : theme.ink.opacity(0.32))
                        .frame(width: 4, height: 4)
                }
            }
            .opacity(isInMonth ? 1 : 0.45)
            .accessibilityElement()
            .accessibilityLabel(marks.past + marks.coming == 0 ? "nothing planned" : "\(marks.past + marks.coming) planned")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(height: Self.height, alignment: .top)
        .glass(.sheet, radius: 18)
    }
}

/// The day that is picked: what it has, by the time of each.
private struct DaySheet: View {
    let day: Date
    let things: [Planned]
    let clock: Clock
    @Environment(\.theme) private var theme

    var body: some View {
        let isToday = clock.isToday(day)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(clock.weekday(day)).font(.ui(15, .semibold)).tracking(-0.2).lineLimit(1)
                    Text(clock.date(day)).font(.ui(12.5)).foregroundStyle(theme.text3).lineLimit(1)
                }
                .turns(clock.date(day), .swaps)
                Spacer(minLength: 0)
                if isToday { Pill(text: "Today", light: .violet).transition(.opacity) }
            }
            .frame(height: 30)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            if things.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "moon.zzz").font(.system(size: 20, weight: .light)).foregroundStyle(theme.text3)
                    Text(day < clock.now && !isToday ? "Nothing is known of this day." : "Nothing is planned.")
                        .font(.ui(12.5)).foregroundStyle(theme.text3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 20)
                .transition(.swaps)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(things) { thing in
                            line(thing).transition(.swaps)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .transition(.swaps)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glass(.sheet, radius: 18)
        .animation(Motion.quick, value: things.map(\.id))
    }

    private func line(_ thing: Planned) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(clock.time(thing.time)).font(.round(12.5, .semibold)).monospacedDigit()
                .foregroundStyle(thing.isPast ? theme.text3 : theme.text2)
                .frame(width: 40, alignment: .leading)
                .padding(.top, 1)
            Circle().fill(thing.isPast ? theme.ink.opacity(0.32) : Brand.green)
                .frame(width: 6, height: 6)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(thing.title).font(.ui(13, .medium)).lineLimit(2)
                    .foregroundStyle(thing.isPast ? theme.text2 : theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                let note = thing.more > 0 ? "\(thing.note) · \(thing.more) more that day" : thing.note
                if !note.isEmpty {
                    Text(note).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}
