import AppKit
import StarfenKit
import SwiftUI

/// How hard an agent thinks. Each level is another world, and the way from the first to the last is one flight: the more it
/// thinks, the more there is to see, until the window can't hold it anymore.
struct EffortSlider<Title: View>: View {
    let levels: [EffortLevel]
    /// The one that is set, by its ID.
    let level: String
    /// In a panel there is less room, so the window is lower.
    var isNarrow = false
    /// What there is to say after what the level means.
    var more = ""
    let choose: (String) -> Void
    @ViewBuilder var title: Title

    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where a hand holds the light, from 0 to 1. Nothing is set before it lets go.
    @State private var held: Double?
    /// What was chosen here, until what is set says the same.
    @State private var wanted: String?
    @State private var isOver = false

    private var last: Int { max(1, levels.count - 1) }
    private var index: Int {
        if let held { return Int((held * Double(last)).rounded()) }
        return levels.firstIndex { $0.id == wanted ?? level } ?? 0
    }

    var body: some View {
        let index = index, now = levels[safe: index]
        /// How far the flight is, from 0 to 1, and how close to the end.
        let far = min(1, max(0, now?.stage ?? 0) / 4), hot = max(0, (far - 0.78) / 0.22)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 8)
                LevelWord(word: now?.title ?? "", far: far, sizes: isNarrow ? (14, 21) : (15, 27))
            }
            .frame(height: 30)
            .padding(.horizontal, 6)
            .zIndex(2)
            window(index)
                .frame(height: high)
                .padding(.top, isNarrow ? 3 : 7)
                .zIndex(1)
            names(index).padding(.top, 9).zIndex(2)
            Text([now?.about ?? "", more].filter { !$0.isEmpty }.joined(separator: " "))
                .font(.ui(12.5)).lineSpacing(1.5).foregroundStyle(theme.text2)
                .id(index)
                .transition(.swaps)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .topLeading)
                .padding(.horizontal, 6)
                .padding(.top, 7)
                .zIndex(2)
        }
        .animation(Motion.quick, value: index)
        .preference(key: NearTheEnd.self, value: hot)
        .onChange(of: level) { if level == wanted { wanted = nil } }
        .task(id: wanted) {
            // A server that doesn't take it, or doesn't answer, has the last word.
            if wanted != nil, (try? await Task.sleep(for: .seconds(6))) != nil { wanted = nil }
        }
        // Reached by the keyboard only: a click must not take the keys from where somebody writes.
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: 12))
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            step(press.key == .rightArrow ? 1 : -1)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("How hard it thinks")
        .accessibilityValue(now.map { "\($0.title). \($0.about)" } ?? "")
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }

    private var high: CGFloat { isNarrow ? 92 : 116 }

    // MARK: The window

    private func window(_ index: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .circular), room = FlightPainter.room
        return GeometryReader { geometry in
            let ends = FlightPainter.ends(geometry.size)
            ZStack {
                shape.fill(Brand.night)
                Flight(scene: .init(
                    stages: levels.map(\.stage), goal: held ?? Double(index) / Double(last), isHeld: held != nil,
                    isNight: theme.sky == .night, isOver: isOver, isStill: stillSky || reduceMotion
                ))
                .padding(.init(top: -room.top, leading: -room.left, bottom: -room.bottom, trailing: -room.right))
                .allowsHitTesting(false)
                shape.strokeBorder(Self.rim, lineWidth: 1).allowsHitTesting(false)
            }
            .contentShape(shape)
            .pointerStyle(held == nil ? .grabIdle : .grabActive)
            .onHover { isOver = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { hold(at: ($0.location.x - ends.from) / max(1, ends.to - ends.from)) }
                    .onEnded { _ in letGo() }
            )
        }
    }

    /// The edge of the glass, where it catches the light.
    private static var rim: LinearGradient {
        LinearGradient(
            stops: [.init(color: .white.opacity(0.34), location: 0), .init(color: .white.opacity(0.05), location: 0.34), .init(color: .white.opacity(0.10), location: 1)],
            startPoint: .top, endPoint: .bottom
        )
    }

    private func names(_ index: Int) -> some View {
        UnderStops(high: high) {
            ForEach(Array(levels.enumerated()), id: \.element.id) { place, one in
                Button {
                    if place != index { thump(place) }
                    pick(one.id)
                } label: {
                    Text(one.title)
                        .font(.ui(11.5, place == index ? .semibold : .regular))
                        .foregroundStyle(place == index ? theme.text : theme.text3)
                        .turns(place == index, alignment: .center)
                        .padding(.horizontal, 4)
                        .frame(height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 18)
    }

    // MARK: What a hand does

    private func hold(at place: Double) {
        let before = index
        held = min(1, max(0, place))
        // It is felt where one level gives way to the next, and more so the harder it thinks.
        if index != before { thump(index) }
    }

    private func thump(_ index: Int) { Thump.play(Double(index) / Double(last)) }

    private func letGo() {
        let one = levels[safe: index]
        held = nil
        if let one { pick(one.id) }
    }

    private func pick(_ id: String) {
        guard id != wanted ?? level else { return }
        wanted = id
        choose(id)
    }

    private func step(_ by: Int) {
        if let one = levels[safe: min(levels.count - 1, max(0, index + by))] { pick(one.id) }
    }
}

/// What the level is called. It grows with it, and gets the colors of the end.
private struct LevelWord: View {
    let word: String
    let far: Double
    let sizes: (from: CGFloat, to: CGFloat)
    @Environment(\.theme) private var theme

    var body: some View {
        let colors = (theme.sky == .night ? [0xA99DFF, 0xFF8FCB, 0xFFC766] : [0x5D3FD8, 0xB02BB4, 0xE0416F]).map { theme.ink.mix(with: Color(hex: $0), by: far) }
        ZStack(alignment: .trailing) {
            Text(word)
                .font(.ui(sizes.to, .semibold)).tracking(-0.5)
                .foregroundStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .fixedSize()
                .id(word)
                .transition(.asymmetric(insertion: .scale(scale: 0.7, anchor: .trailing).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.07))))
        }
        // It is set in its largest size, so that nothing around it moves when it grows.
        .scaleEffect((sizes.from + (sizes.to - sizes.from) * far) / sizes.to, anchor: .trailing)
        .animation(Motion.bounce, value: word)
    }
}

/// Puts each name under its level. The outer ones stay inside of the window.
private struct UnderStops: Layout {
    let high: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 280, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ends = FlightPainter.ends(CGSize(width: bounds.width, height: high))
        for (index, name) in subviews.enumerated() {
            let half = name.sizeThatFits(.unspecified).width / 2, share = subviews.count > 1 ? CGFloat(index) / CGFloat(subviews.count - 1) : 1
            let middle = min(max(ends.from + (ends.to - ends.from) * share, half + 2), bounds.width - half - 2)
            name.place(at: CGPoint(x: bounds.minX + middle, y: bounds.midY), anchor: .center, proposal: .unspecified)
        }
    }
}

// MARK: The card around it

/// How close to its end a slider in a card is, from 0 to 1.
private struct NearTheEnd: PreferenceKey {
    static let defaultValue = 0.0
    static func reduce(value: inout Double, nextValue: () -> Double) { value = max(value, nextValue()) }
}

extension View {
    /// Lets a card glow while the slider in it is at its end.
    func glowsAtTheEnd(radius: CGFloat) -> some View { modifier(EndGlow(radius: radius)) }
}

private struct EndGlow: ViewModifier {
    let radius: CGFloat
    @State private var hot = 0.0
    @Environment(\.stillSky) private var stillSky

    func body(content: Content) -> some View {
        content
            .overlay {
                Lights<EndGlowView>(isStill: stillSky, isPaused: false) { [hot, radius] in ($0.radius, $0.hot) = (radius, hot) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onPreferenceChange(NearTheEnd.self) { value in Task { @MainActor in hot = value } }
    }
}

/// The light around a card: a rim of it, and a wide soft one that lies on everything beside the card.
private final class EndGlowView: LightsView {
    var radius: CGFloat = 16
    var hot = 0.0
    private let all = CALayer(), rim = CALayer(), near = CALayer(), far = CALayer(), outside = CAShapeLayer()
    private var shown = 0.0

    override func build() {
        for (light, color, opacity, spread) in [(far, Light.violet, 0.40, 46.0), (near, Light.pink, 0.36, 24.0)] {
            light.shadowColor = color.layerColor()
            light.shadowOpacity = Float(opacity)
            light.shadowRadius = spread
            light.shadowOffset = CGSize(width: 0, height: light === near ? 8 : 0)
        }
        let around = CALayer()
        around.addSublayer(far)
        around.addSublayer(near)
        // Only what is beside the card is lit: the card itself stays as clear as it is.
        outside.fillRule = .evenOdd
        around.mask = outside
        rim.borderWidth = 1
        rim.borderColor = Light.violet.layerColor(0.62)
        rim.cornerCurve = .continuous
        all.addSublayer(around)
        all.addSublayer(rim)
        all.opacity = 0
        layer?.addSublayer(all)
    }

    override func place() {
        let shape = CGPath(roundedRect: bounds, cornerWidth: min(radius, bounds.width / 2), cornerHeight: min(radius, bounds.height / 2), transform: nil)
        let reach = CGMutablePath()
        reach.addRect(bounds.insetBy(dx: -160, dy: -160))
        reach.addPath(shape)
        outside.path = reach
        (near.shadowPath, far.shadowPath) = (shape, shape)
        rim.frame = bounds
        rim.cornerRadius = radius
    }

    override func move() {
        guard shown != hot else { return }
        if !isStill {
            let change = CABasicAnimation(keyPath: "opacity")
            change.fromValue = all.presentation()?.opacity ?? all.opacity
            change.toValue = hot
            change.duration = hot > shown ? 0.7 : 0.35
            change.timingFunction = CAMediaTimingFunction(name: .easeOut)
            change.fillMode = .backwards
            all.add(change, forKey: "hot")
        }
        shown = hot
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        all.opacity = Float(hot)
        CATransaction.commit()
    }
}
