import StarfenKit
import SwiftUI

/// When the Personal Agent comes by itself: how long it sleeps, how far apart it speaks up, and when it woke up last.
struct WakesPart: View {
    @Environment(AppModel.self) private var model
    @State private var open: String?
    /// The times under the pointer while a handle is moved, before they count.
    @State private var sleep: SpanLine.Span?
    @State private var silence: SpanLine.Span?

    var body: some View {
        let personal = model.world.personal
        let asleep = sleep ?? .init(personal.shortestSleep, personal.longestSleep)
        SettingsPart(title: "When it comes by itself") {
            FoldRow(symbol: "moon.zzz", title: "Sleeps in between", value: asleep.words, isFirst: true, isOpen: $open.isAt("sleep")) {
                FoldWords("It chooses when it wakes up, between these two.")
                SpanLine(span: .init(personal.shortestSleep, personal.longestSleep), moves: $sleep) {
                    model.perform(.setSleep(shortest: $0.shortest, longest: $0.longest))
                }
                .padding(.top, 14)
                HStack(spacing: 10) {
                    Text("Look around if nothing else woke it for \(SleepScale.words(asleep.longest))").font(.ui(12.5)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Toggle2(isOn: Binding { personal.looksAround } set: { model.perform(.setLooksAround($0)) }).accessibilityLabel("Look around")
                }
                .padding(.top, 14)
            }
            if let least = personal.speaksEvery, let most = personal.silentFor {
                let silent = silence ?? .init(least, most)
                FoldRow(symbol: "text.bubble", title: "Speaks up by itself", value: silent.words, isOpen: $open.isAt("silence")) {
                    FoldWords("Between two things that it says by itself, it leaves you alone for \(SleepScale.words(silent.shortest)) at least, and is silent for \(SleepScale.words(silent.longest)) at most.")
                    SpanLine(span: .init(least, most), moves: $silence) { model.perform(.setSilence(shortest: $0.shortest, longest: $0.longest)) }
                        .padding(.top, 14)
                }
            }
            lately
        }
    }

    private var lately: some View {
        let clock = model.clock
        let past = model.world.personal.wakes.filter { $0.time <= clock.now }.sorted { $0.time > $1.time }.prefix(6)
        let when: (Wake) -> String = { clock.isToday($0.time) ? clock.time($0.time) : "\(clock.shortDay($0.time)) \(clock.time($0.time))" }
        return FoldRow(symbol: "clock.arrow.circlepath", title: "Woke up last", value: past.first.map(when) ?? "Not yet", isOpen: $open.isAt("lately")) {
            if past.isEmpty { FoldWords("It hasn’t woken up by itself so far.") }
            // All of them begin at the same place, also under a time with its day.
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                ForEach(Array(past)) { wake in WakeLine(when: when(wake), wake: wake).transition(.swaps) }
            }
            .animation(Motion.fold, value: past.map(\.id))
        }
    }
}

private struct WakeLine: View {
    let when: String
    let wake: Wake
    @Environment(\.theme) private var theme

    var body: some View {
        GridRow {
            Text(when).font(.round(12.5)).monospacedDigit().foregroundStyle(theme.text2).fixedSize()
            Text(wake.title).font(.ui(12.5)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(wake.outcome).font(.ui(12)).foregroundStyle(wake.isQuiet ? theme.text3 : theme.text(.violet)).fixedSize()
                .gridColumnAlignment(.trailing)
        }
        .frame(height: 28)
    }
}

/// The least and the most of a time, as two handles on one line. Each of them gets all the way to its end, and rests at
/// times that people say.
struct SpanLine: View {
    struct Span: Equatable {
        var shortest: Int
        var longest: Int

        init(_ shortest: Int, _ longest: Int) { (self.shortest, self.longest) = (shortest, longest) }

        var words: String { "\(SleepScale.words(shortest)) – \(SleepScale.words(longest))" }
    }

    let span: Span
    /// What it would be if the handle that is held were let go now.
    @Binding var moves: Span?
    let set: (Span) -> Void
    @Environment(\.theme) private var theme
    /// The handle that is held, and where on the line it is. It follows the pointer, and not only from stop to stop.
    @State private var held: (isLongest: Bool, place: Double)?

    private static let handle = CGSize(width: 26, height: 18), line: CGFloat = 6
    private static let named = [5, 30, 120, 360, 1440]

    private var now: Span { moves ?? span }

    private func place(isLongest: Bool) -> Double {
        if let held, held.isLongest == isLongest { return held.place }
        return SleepScale.place(isLongest ? now.longest : now.shortest)
    }

    var body: some View {
        GeometryReader { geometry in
            // The middle of a handle goes from half of its width to half of its width: at the end, its edge is the line's.
            let from = Self.handle.width / 2, length = max(1, geometry.size.width - Self.handle.width)
            let low = from + place(isLongest: false) * length, high = from + place(isLongest: true) * length
            ZStack(alignment: .topLeading) {
                Capsule().fill(theme.ink.opacity(0.13)).frame(height: Self.line).offset(y: (Self.handle.height - Self.line) / 2)
                Capsule().fill(LinearGradient(colors: [Brand.violet, Brand.glacier], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, high - low), height: Self.line).offset(x: low, y: (Self.handle.height - Self.line) / 2)
                ForEach(Self.named, id: \.self) { minutes in
                    // Those at the ends stand flush with the line, and the others under their place on it.
                    let at = SleepScale.place(minutes)
                    Text(SleepScale.words(minutes)).font(.ui(10.5)).foregroundStyle(theme.text3).fixedSize()
                        .frame(width: 60, alignment: at == 0 ? .leading : at == 1 ? .trailing : .center)
                        .offset(x: at == 0 ? 0 : at == 1 ? geometry.size.width - 60 : from + at * length - 30, y: Self.handle.height + 7)
                }
                knob(isLongest: false, at: low, from: from, length: length)
                knob(isLongest: true, at: high, from: from, length: length)
            }
            .coordinateSpace(name: "span")
        }
        .frame(height: Self.handle.height + 21)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("From \(SleepScale.words(now.shortest)) to \(SleepScale.words(now.longest))")
    }

    private func knob(isLongest: Bool, at x: CGFloat, from: CGFloat, length: CGFloat) -> some View {
        let isHeld = held?.isLongest == isLongest
        return Capsule().fill(.white)
            .shadow(color: .black.opacity(theme.sky == .day ? 0.24 : 0.5), radius: isHeld ? 5 : 2.5, y: 1)
            .frame(width: Self.handle.width, height: Self.handle.height)
            .scaleEffect(isHeld ? 1.14 : 1)
            .animation(Motion.quick, value: isHeld)
            .contentShape(Rectangle().inset(by: -7))
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("span")).onChanged { drag in
                move(isLongest, to: Double((drag.location.x - from) / length))
            }.onEnded { _ in letGo() })
            .offset(x: x - Self.handle.width / 2)
    }

    private func move(_ isLongest: Bool, to place: Double) {
        // It stops short of the other one.
        let least = isLongest ? SleepScale.place(SleepScale.above(span.shortest)) : 0
        let most = isLongest ? 1 : SleepScale.place(SleepScale.below(span.longest))
        let place = min(most, max(least, place)), minutes = SleepScale.minutes(at: place)
        held = (isLongest, place)
        let next = isLongest ? Span(span.shortest, minutes) : Span(minutes, span.longest)
        if next != moves { moves = next }
    }

    private func letGo() {
        let next = now
        withAnimation(Motion.spring) {
            held = nil
            if next != span { set(next) }
        }
        moves = nil
    }
}
