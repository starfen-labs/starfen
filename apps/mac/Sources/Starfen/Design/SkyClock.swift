import AppKit
import StarfenKit
import SwiftUI

/// A time of the day, on a ring of that day's sky: the sun stands where it does then, and at night the moon. One pulls it
/// along, or types the time in the middle.
struct SkyClock: View {
    /// The time, in minutes of the day.
    @Binding var minute: Int
    /// The first time that is still to come, if it is about today. What is before that is faint.
    var first: Int?
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the sun is, in minutes that go on after midnight, so that it never runs back the whole way around.
    @State private var stands: Double
    /// Whether it is pulled right now. It then follows the pointer, and settles once it is let go.
    @State private var isPulled = false
    /// Whether it is pulled farther than to where it was first pressed.
    @State private var isTurning = false
    @State private var typed = TypedTime()
    /// Whether the keys go to the digits.
    @State private var isTyped = false

    static let size: CGFloat = 176
    private static let band: CGFloat = 17
    private static let bead: CGFloat = 27

    init(minute: Binding<Int>, first: Int? = nil) {
        _minute = minute
        self.first = first
        _stands = State(initialValue: Double(minute.wrappedValue))
    }

    var body: some View {
        ZStack {
            glow
            ring
            hours
            sun
            Color.clear.contentShape(Around(width: Self.band + 16), eoFill: true).gesture(pull)
            digits
        }
        .frame(width: Self.size, height: Self.size)
        .onChange(of: minute) {
            guard !isPulled else { return }
            settle(reduceMotion ? nil : Motion.glide)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time")
        .accessibilityValue(words(minute))
        .accessibilityAdjustableAction { way in
            minute = DayRing.step(Double(minute + (way == .increment ? 15 : DayRing.day - 15)), by: 15)
        }
    }

    private func words(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    // MARK: The sky

    private var ring: some View {
        let sky = AngularGradient(stops: DaySky.around, center: .center, angle: .degrees(-90))
        return ZStack {
            Circle().strokeBorder(sky, lineWidth: Self.band)
            stars
            // The band is a groove in the glass: the light falls on its lower edge.
            Circle().strokeBorder(LinearGradient(colors: [.black.opacity(0.12), .white.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            Circle().inset(by: Self.band - 1)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .black.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .mask {
            // What is over today is hardly there any more.
            ZStack {
                Circle().strokeBorder(.black.opacity(first == nil ? 1 : 0.2), lineWidth: Self.band)
                if let first {
                    Circle().inset(by: Self.band / 2)
                        .trim(from: 0, to: 1 - Double(first) / Double(DayRing.day))
                        .stroke(.black, style: StrokeStyle(lineWidth: Self.band, lineCap: .butt))
                        .rotationEffect(.degrees(DayRing.degrees(Double(first)) - 90))
                        .transition(.opacity)
                }
            }
            .animation(Motion.glide, value: first)
        }
        .opacity(theme.sky == .night ? 0.92 : 1)
    }

    private var stars: some View {
        // Where they stand on the band: at what time, and how far from its middle.
        ForEach([(22.4, 2.5, 1.6), (23.3, -3.0, 1.1), (0.3, 3.2, 1.3), (1.4, -1.5, 1.8), (2.5, 3.0, 1.1), (3.4, -2.8, 1.4)], id: \.0) { hour, aside, size in
            Circle().fill(.white.opacity(0.85)).frame(width: size, height: size)
                .offset(y: -(Self.size - Self.band) / 2 + aside)
                .rotationEffect(.degrees(DayRing.degrees(hour * 60)))
        }
    }

    /// The light of that hour, on the glass inside of the ring.
    private var glow: some View {
        let isNight = theme.sky == .night
        return Circle().inset(by: Self.band)
            .fill(RadialGradient(colors: [DaySky.light(at: minute).opacity(isNight ? 0.24 : 0.2), .clear], center: .center, startRadius: 0, endRadius: Self.size / 2 - Self.band))
            .animation(Motion.glide, value: minute / 30)
    }

    private var hours: some View {
        ForEach([0, 6, 12, 18], id: \.self) { hour in
            let around = DayRing.degrees(Double(hour * 60)) * .pi / 180, far = Self.size / 2 - Self.band - 11
            Text(verbatim: "\(hour)").font(.round(9.5, .semibold)).foregroundStyle(theme.text3)
                .offset(x: sin(around) * far, y: -cos(around) * far)
        }
    }

    // MARK: The sun and the moon

    private var sun: some View {
        let day = DaySky.day(at: minute), isNight = theme.sky == .night
        return ZStack {
            Circle().fill(RadialGradient(colors: [Color(hex: 0xE9E6FF), Color(hex: 0xB7B0F2)], center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: Self.bead * 0.7))
                .overlay { Moon().fill(Color(hex: 0x6E62C9).opacity(0.32)) }
            sun(0xFFF6DC, 0xFFC34F).opacity(day)
            // Close to the horizon it is red.
            sun(0xFFE2C4, 0xFF7E5C).opacity(min(day, DaySky.low(at: minute)))
            Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
        }
        .frame(width: Self.bead, height: Self.bead)
        .shadow(color: (day > 0.5 ? Brand.ember : Brand.violet).opacity(isNight ? 0.7 : 0.55), radius: isPulled ? 11 : 7)
        .shadow(color: .black.opacity(0.22), radius: 2.5, y: 1.5)
        .scaleEffect(isPulled ? 1.14 : 1)
        // It goes along the ring, and stays upright.
        .rotationEffect(.degrees(-DayRing.degrees(stands)))
        .offset(y: -(Self.size - Self.band) / 2)
        .rotationEffect(.degrees(DayRing.degrees(stands)))
        .animation(Motion.quick, value: isPulled)
    }

    private func sun(_ light: UInt32, _ color: UInt32) -> some View {
        Circle().fill(RadialGradient(colors: [Color(hex: light), Color(hex: color)], center: UnitPoint(x: 0.42, y: 0.38), startRadius: 0, endRadius: Self.bead * 0.62))
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { pull in
                let x = pull.location.x - Self.size / 2, y = pull.location.y - Self.size / 2
                var time = DayRing.minute(x: x, y: y)
                if let first { time = DayRing.within(time, from: first) }
                // Farther out, the same way of the hand is less time, so it is finer there.
                let step = hypot(x, y) > Self.size / 2 + 44 ? 5 : 15
                let far = DayRing.way(from: stands, to: time)
                // It goes to a click softly, and then stays with the pointer.
                withAnimation(isPulled && abs(far) < 60 ? .interactiveSpring(response: 0.12, dampingFraction: 0.9) : Motion.quick) { stands += far }
                (isPulled, isTurning) = (true, isPulled)
                take(DayRing.step(time, by: step))
            }
            .onEnded { _ in
                (isPulled, isTurning) = (false, false)
                settle(reduceMotion ? nil : Motion.spring)
            }
    }

    private func take(_ time: Int) {
        var time = time
        if let first, time < first { time = first }
        guard time != minute else { return }
        // A trackpad clicks at each full hour.
        if time / 60 != minute / 60 { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        withAnimation(Motion.quick) { minute = time }
    }

    private func settle(_ motion: Animation?) {
        withAnimation(motion) { stands += DayRing.way(from: stands, to: Double(minute)) }
    }

    // MARK: The digits

    private var digits: some View {
        HStack(spacing: 0) {
            part(.hour, minute / 60)
            Text(verbatim: ":").font(.round(28, .semibold)).foregroundStyle(theme.text3).offset(y: -2)
            part(.minute, minute % 60)
        }
        .overlay {
            DigitKeys(isTyped: $isTyped, press: press) { isRight in typed.go(to: isRight ? .minute : .hour) }
        }
        .animation(Motion.quick, value: isTyped)
        .animation(Motion.quick, value: typed.part)
        .help("Click to type the time")
    }

    private func part(_ part: TypedTime.Part, _ number: Int) -> some View {
        let isOn = isTyped && typed.part == part
        return Text(verbatim: String(format: "%02d", number))
            .font(.round(28, .semibold)).monospacedDigit()
            .foregroundStyle(isOn ? theme.word(on: .violet) : theme.text)
            // Its digits roll to a new time. While it is turned, one comes after the other too fast for that.
            .contentTransition(isTurning ? .identity : .numericText(value: Double(number)))
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(cgColor: theme.tint(.violet)).opacity(isOn ? 0.28 : 0)) }
    }

    /// What a key does to the digits. Whatever does nothing there goes on to others.
    private func press(_ key: String, _ isShifted: Bool) -> Bool {
        switch key {
        case "\u{F700}", "\u{F701}": change { typed.step(up: key == "\u{F700}", from: minute) }
        case "\u{F702}": typed.go(to: .hour)
        case "\u{F703}", ":", ".": typed.go(to: .minute)
        case "\t" where typed.part == .hour && !isShifted: typed.go(to: .minute)
        case "\u{19}" where typed.part == .minute: typed.go(to: .hour)
        case "\u{7F}":
            typed.go(to: typed.part)
            change { typed.part == .hour ? minute % 60 : minute / 60 * 60 }
        default:
            guard let digit = key.first?.wholeNumberValue, key.count == 1 else { return false }
            change { typed.type(digit, into: minute) }
        }
        return true
    }

    private func change(_ time: () -> Int) {
        let new = time()
        withAnimation(Motion.quick) { minute = new }
    }
}

/// Lies over the digits and takes the keys for them, once they are clicked.
private struct DigitKeys: NSViewRepresentable {
    @Binding var isTyped: Bool
    let press: (_ key: String, _ isShifted: Bool) -> Bool
    let click: (_ isRight: Bool) -> Void

    func makeNSView(context: Context) -> DigitTaker { DigitTaker() }

    func updateNSView(_ view: DigitTaker, context: Context) {
        (view.press, view.click) = (press, click)
        view.isTaking = { isTyped = $0 }
    }
}

final class DigitTaker: NSView {
    var press: (String, Bool) -> Bool = { _, _ in false }
    var click: (Bool) -> Void = { _ in }
    var isTaking: (Bool) -> Void = { _ in }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        click(convert(event.locationInWindow, from: nil).x > bounds.midX)
    }

    override func becomeFirstResponder() -> Bool {
        isTaking(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        isTaking(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let held = event.modifierFlags.intersection([.command, .control, .option]), key = event.characters ?? ""
        if key == "\r" || key == "\u{1B}" { return _ = window?.makeFirstResponder(nil) }
        if !held.isEmpty || !press(key, event.modifierFlags.contains(.shift)) { super.keyDown(with: event) }
    }
}

/// The part of the ring that takes the pointer.
private struct Around: Shape {
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: rect.insetBy(dx: -8, dy: -8))
        path.addEllipse(in: rect.insetBy(dx: width - 8, dy: width - 8))
        return path
    }
}

/// The side of the moon that is in the dark.
private struct Moon: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: rect).subtracting(Path(ellipseIn: rect.offsetBy(dx: -rect.width * 0.26, dy: -rect.height * 0.12)))
    }
}

/// The colors of the sky through a day.
enum DaySky {
    /// From one midnight to the next, by the hour.
    private static let stops: [(hour: Double, color: UInt32)] = [
        (0, 0x17123F), (3, 0x1E1758), (5, 0x5B44B8), (6.3, 0xF284BC), (7.3, 0xFFC36B), (8.3, 0xFBEFC4), (9.6, 0x96EAF0), (12, 0x5FD8F0),
        (14.8, 0x96EAF0), (16, 0xFBEFC4), (17, 0xFFC976), (18, 0xFF9E7A), (19, 0xF07DBE), (20.4, 0x7C68E6), (22, 0x2C2275), (24, 0x17123F),
    ]

    /// The light that falls into a room then.
    private static let lights: [(hour: Double, color: UInt32)] = [
        (0, 0x6A55D8), (5, 0x7C68E6), (6.5, 0xF284BC), (8, 0xFF9E7A), (9.5, 0x49EAF2), (15, 0x49EAF2), (17, 0xFF9E7A), (19, 0xF07DBE), (21, 0x7C68E6), (24, 0x6A55D8),
    ]

    static func light(at minute: Int) -> Color {
        let hour = Double(minute) / 60
        let next = lights.firstIndex { $0.hour > hour } ?? lights.count - 1
        let (one, other) = (lights[next - 1], lights[next])
        return Color(hex: one.color).mix(with: Color(hex: other.color), by: (hour - one.hour) / (other.hour - one.hour))
    }

    /// The same around the ring, clockwise from noon.
    static let around: [Gradient.Stop] = {
        let afternoon = stops.filter { $0.hour >= 12 }.map { Gradient.Stop(color: Color(hex: $0.color), location: ($0.hour - 12) / 24) }
        let morning = stops.filter { $0.hour <= 12 && $0.hour > 0 }.map { Gradient.Stop(color: Color(hex: $0.color), location: ($0.hour + 12) / 24) }
        return afternoon + morning
    }()

    /// How much of a day it is: 1 while the sun is up, and 0 at night.
    static func day(at minute: Int) -> Double {
        let hour = Double(minute) / 60
        return min(1, max(0, min((hour - 5.2) / 0.8, (19.6 - hour) / 0.8)))
    }

    /// How close the sun is to the horizon: 1 as it goes up or down.
    static func low(at minute: Int) -> Double {
        let hour = Double(minute) / 60
        return min(1, max(0, max((8 - hour) / 1.6, (hour - 16.8) / 1.6)))
    }
}
