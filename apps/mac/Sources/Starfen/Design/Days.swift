import StarfenKit
import SwiftUI

/// The number of a day, and what it says about it: today is violet, and the chosen one lies on a disc of glass.
struct DayNumber: View {
    let text: String
    var isChosen = false
    var isToday = false
    var isFaint = false
    var size: CGFloat = 13
    @Environment(\.theme) private var theme

    var body: some View {
        Text(verbatim: text)
            .font(.round(size, isChosen || isToday ? .bold : .medium))
            .foregroundStyle(isChosen ? theme.word(on: .violet) : isToday ? theme.text(.violet) : isFaint ? theme.text3.opacity(0.5) : theme.text)
            .turns([isChosen, isToday, isFaint], alignment: .center)
    }
}

/// A month to choose a day from. Its six weeks always take the same room, and the disc glides from one day to the next.
struct MonthDays<Under: View>: View {
    /// A day of the month that shows, and the one that is chosen.
    let month: Date
    let chosen: Date
    let clock: Clock
    var cell = CGSize(width: 34, height: 28)
    /// How much of a cell's height is for what stands under its number.
    var under: CGFloat = 0
    /// What is over can't be chosen, where that would make no sense.
    var isOnlyAhead = false
    /// Chooses a day, and says which month to show with it.
    let choose: (_ day: Date, _ month: Date) -> Void
    @ViewBuilder var mark: (_ day: Date, _ isInMonth: Bool) -> Under
    @Environment(\.theme) private var theme

    private static var disc: CGFloat { 26 }

    static func height(cell: CGFloat) -> CGFloat { 30 + 22 + 6 * cell }

    private func isSame(_ one: Date, _ other: Date, _ part: Calendar.Component = .day) -> Bool {
        clock.calendar.isDate(one, equalTo: other, toGranularity: part)
    }

    var body: some View {
        let days = clock.weeks(of: month, from: Calendar.autoupdatingCurrent.firstWeekday)
        VStack(spacing: 0) {
            head.frame(height: 30).padding(.leading, (cell.width - 18) / 2)
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { day in
                    Text(clock.weekday(day).prefix(2)).font(.ui(10.5, .semibold)).foregroundStyle(theme.text3).frame(width: cell.width)
                }
            }
            .frame(height: 22)
            .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                if let place = days.firstIndex(where: { isSame($0, chosen) }) {
                    LitDisc(size: Self.disc)
                        .frame(width: cell.width, height: cell.height - under)
                        .offset(x: CGFloat(place % 7) * cell.width, y: CGFloat(place / 7) * cell.height)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(days.dropFirst(week * 7).prefix(7), id: \.self, content: number)
                        }
                    }
                }
                .id(days.first)
                .transition(.swaps)
            }
        }
    }

    private var head: some View {
        HStack(spacing: 2) {
            Text(clock.month(month)).font(.ui(cell.width > 36 ? 15 : 13.5, .semibold)).tracking(-0.2).foregroundStyle(theme.text).lineLimit(1)
                .turns(clock.month(month), .swaps)
            Spacer(minLength: 4)
            if !isOnlyAhead, !isSame(month, clock.now, .month) || !isSame(chosen, clock.now) {
                Button("Today") { choose(clock.now, clock.now) }
                    .buttonStyle(.star(.plain, size: .small))
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            turn("chevron.left", "The month before", by: -1)
                .disabled(isOnlyAhead && isSame(month, clock.now, .month))
            turn("chevron.right", "The month after", by: 1)
        }
    }

    private func turn(_ symbol: String, _ name: String, by months: Int) -> some View {
        Button {
            guard let other = clock.calendar.date(byAdding: .month, value: months, to: month) else { return }
            choose(chosen, other)
        } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.text2)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(TurnStyle())
        .help(name)
        .accessibilityLabel(name)
    }

    private func number(_ day: Date) -> some View {
        let isInMonth = isSame(day, month, .month), isChosen = isSame(day, chosen)
        let isOver = isOnlyAhead && day < clock.calendar.startOfDay(for: clock.now)
        return Button {
            choose(day, day)
        } label: {
            VStack(spacing: 0) {
                DayNumber(text: "\(clock.calendar.component(.day, from: day))", isChosen: isChosen, isToday: isSame(day, clock.now), isFaint: !isInMonth || isOver, size: cell.width > 36 ? 13 : 12.5)
                    .frame(height: cell.height - under)
                mark(day, isInMonth).frame(height: under, alignment: .top)
            }
            .frame(width: cell.width, height: cell.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(TurnStyle(scale: 0.9, isOff: 0.62))
        .disabled(isOver)
        .accessibilityLabel(clock.day(day))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A press that is felt, and what can't be pressed is fainter.
private struct TurnStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    var isOff = 0.3
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : isOff)
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.spring, value: configuration.isPressed)
    }
}

/// The days of a week, each on or off, and the choices that most people make of them.
struct WeekDays: View {
    @Binding var days: Set<Int>
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 0) {
                // The week begins as the user's own does.
                let first = Calendar.autoupdatingCurrent.firstWeekday - 1
                ForEach(0..<7, id: \.self) { place in day((first + place) % 7) }
            }
            HStack(spacing: 4) {
                ForEach([("Every day", Rhythm.everyDay), ("Weekdays", Rhythm.weekdays), ("Weekends", Rhythm.weekend)], id: \.0) { name, set in
                    Button { withAnimation(Motion.quick) { days = set } } label: {
                        Text(name).font(.ui(11.5, .medium)).foregroundStyle(days == set ? theme.text(.violet) : theme.text3).turns(days == set)
                            .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(days == set ? .isSelected : [])
                }
            }
        }
    }

    private func day(_ day: Int) -> some View {
        let isOn = days.contains(day), name = Calendar(identifier: .gregorian).weekdaySymbols[day]
        return Button { withAnimation(Motion.quick) { days.formSymmetricDifference([day]) } } label: {
            ZStack {
                Circle().fill(theme.well).padding(1)
                if isOn { LitDisc(size: 30).transition(.scale(scale: 0.5).combined(with: .opacity)) }
                DayNumber(text: String(name.prefix(2)), isChosen: isOn, size: 11.5)
            }
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A day of every month, from the 1st to the 31st.
struct MonthDates: View {
    @Binding var day: Int
    private let cell = CGSize(width: 34, height: 32)

    var body: some View {
        ZStack(alignment: .topLeading) {
            LitDisc(size: 26)
                .frame(width: cell.width, height: cell.height)
                .offset(x: CGFloat((day - 1) % 7) * cell.width, y: CGFloat((day - 1) / 7) * cell.height)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<5, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(Array((week * 7 + 1)...min(week * 7 + 7, 31)), id: \.self) { one in
                            Button { withAnimation(Motion.spring) { day = one } } label: {
                                DayNumber(text: "\(one)", isChosen: one == day, size: 12.5)
                                    .frame(width: cell.width, height: cell.height).contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle(scale: 0.9))
                            .accessibilityLabel("Day \(one)")
                            .accessibilityAddTraits(one == day ? .isSelected : [])
                        }
                    }
                }
            }
        }
    }
}
