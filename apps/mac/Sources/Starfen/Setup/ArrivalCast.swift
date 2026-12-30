import AppKit
import QuartzCore
import StarfenKit
import SwiftUI

/// The places that a page has for those who are on it: each agent by its ID, and the Personal Agent.
struct Spots: PreferenceKey {
    struct Spot: Hashable {
        let who: String
        /// Nil for the window after the pages.
        let page: Arrival.Page?
    }

    static let defaultValue: [Spot: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Spot: Anchor<CGRect>], nextValue: () -> [Spot: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

extension View {
    /// Someone stands here for as long as this page is the one that is shown.
    func spot(_ who: String, on page: Arrival.Page?, isThere: Bool = true) -> some View {
        transformAnchorPreference(key: Spots.self, value: .bounds) { spots, place in
            if isThere { spots[Spots.Spot(who: who, page: page)] = place }
        }
    }
}

/// Those who are on the first pages: the agents by their marks, and the Personal Agent. They aren't on any one page, but go
/// from place to place. An agent without a place on a page is with the Personal Agent, out of sight.
struct ArrivalCast: View {
    let arrival: Arrival
    let spots: [Spots.Spot: Anchor<CGRect>]
    @Environment(AppModel.self) private var model
    @Environment(\.isPicture) private var isPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many of the agents that are here lit up, one after the other.
    @State private var lit = 0
    /// The Personal Agent just woke up, and stretches.
    @State private var wakes = false

    /// The Personal Agent's place.
    static let agent = "personal"

    private var isAwake: Bool { !model.world.personal.thinking.needsModel }

    var body: some View {
        GeometryReader { space in
            let place = { (who: String) in spots[Spots.Spot(who: who, page: arrival.page)].map { space[$0] } }
            let home = arrival.isLeaving ? spots[Spots.Spot(who: Self.agent, page: nil)].map { space[$0] } : nil
            let own = home ?? place(Self.agent)
            ZStack(alignment: .topLeading) {
                if arrival.page == .reading, let own {
                    let lanes = arrival.agents.compactMap { agent in
                        place(agent.id).map { StreamsView.Lane(from: $0.middle, to: own.middle, isOn: arrival.read.contains(agent.id) && !arrival.isOver) }
                    }
                    Streams(lanes: lanes).transition(.opacity)
                    MindGlow().frame(width: own.width * 3, height: own.width * 3).position(own.middle)
                        .opacity(arrival.isOver ? 0 : 1)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                ForEach(Array(arrival.agents.enumerated()), id: \.element.id) { index, agent in
                    let spot = place(agent.id)
                    if let at = spot ?? own {
                        MarkOnStage(agent: agent, size: spot?.width ?? 14, isLit: isLit(agent), isLed: isLed(agent), isRead: isRead(agent), face: model.world.personal.emoji)
                            .opacity(spot != nil && !arrival.isLeaving ? 1 : 0)
                            .position(at.middle)
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }
                if let own {
                    Orb(emoji: model.world.personal.emoji, size: 96, asleep: !isAwake)
                        .scaleEffect(own.width / 96 * (wakes ? 0.76 : 1))
                        .opacity(arrival.isLeaving && home == nil ? 0 : 1)
                        .position(own.middle)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: arrival.installed.count) { await light() }
        .onChange(of: isAwake) {
            guard isAwake, !reduceMotion else { return }
            wakes = true
            withAnimation(Motion.bounce) { wakes = false }
        }
    }

    private func isLit(_ agent: Introduction.Found) -> Bool {
        guard let index = arrival.installed.firstIndex(where: { $0.id == agent.id }), index < lit || isPicture else { return false }
        // On the page where they are read, each lights up as soon as it was.
        return arrival.page != .reading || arrival.read.contains(agent.id)
    }

    /// Whether the Personal Agent may give this one work, on the page where that is chosen. Nil elsewhere.
    private func isLed(_ agent: Introduction.Found) -> Bool? {
        arrival.page == .agents ? agent.taker(in: model.world, isKnown: arrival.isKnown)?.canBeLed : nil
    }

    /// Whether what this one knows is read, on the page where that is chosen. Nil elsewhere.
    private func isRead(_ agent: Introduction.Found) -> Bool? {
        arrival.page == .sources ? arrival.isChosen(agent) : nil
    }

    private func light() async {
        while lit < arrival.installed.count {
            try? await Task.sleep(for: .milliseconds(lit == 0 ? 320 : 240))
            if Task.isCancelled { return }
            withAnimation(Motion.bounce) { lit += 1 }
        }
    }
}

private extension CGRect {
    var middle: CGPoint { CGPoint(x: midX, y: midY) }
}

/// An agent's mark: on a tile of glass where there is room, and by itself in a row.
private struct MarkOnStage: View {
    let agent: Introduction.Found
    let size: CGFloat
    let isLit: Bool
    /// Whether the Personal Agent may give it work, where that shows. Nil where it doesn't.
    var isLed: Bool?
    /// Whether what it knows is read, where that is chosen. Nil where it isn't.
    var isRead: Bool?
    /// The Personal Agent's emoji, for its small picture at the corner.
    var face = ""
    @Environment(\.theme) private var theme

    private static let full: CGFloat = 88
    /// How much of a tile there is at this size, between a mark in a row and one at its largest.
    private var tile: Double { Double(min(1, max(0, (size - 30) / 26))) }
    private var light: Light { agent.isSignedIn == false ? .ember : .green }

    var body: some View {
        // One that the user keeps to themselves, or leaves out, stands back. One that takes work has a ring and the Personal
        // Agent beside it, and one that is read has the ring.
        let isKept = isLed == false || isRead == false, takes = isLed == true && isLit ? tile : 0
        let ring = isRead == true && isLit ? tile : takes
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [light.color.opacity(0.5 * theme.glow), light.color.opacity(0.16 * theme.glow), .clear], center: .center, startRadius: 0, endRadius: 82))
                .frame(width: 164, height: 164)
                .opacity(isLit ? tile * (isKept ? 0.45 : 1) : 0)
                .scaleEffect(isLit ? 1 : 0.5)
            Color.clear.frame(width: Self.full, height: Self.full)
                .glass(.sheet, radius: 26)
                .opacity(tile * (isKept ? 0.6 : 1))
            AgentIcon(agent: agent.id, name: agent.name, size: 44, isBare: true)
                // In a row it is as large as the row's own signs.
                .scaleEffect(1 + (1 - tile) * (Self.full / 44 * 0.98 - 1))
                .saturation(isKept ? 0.4 : 1)
                .opacity(isKept ? 0.6 : 1)
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Brand.violet, lineWidth: 2.5)
                .shadow(color: Brand.violet.opacity(0.7 * theme.glow), radius: 9)
                .frame(width: Self.full, height: Self.full)
                .opacity(ring)
            LeadsBadge(emoji: face, size: 28)
                .scaleEffect(takes > 0 ? 1 : 0.4)
                .opacity(takes)
                .offset(x: 38, y: 38)
        }
        .frame(width: Self.full, height: Self.full)
        .scaleEffect(size / Self.full * (isLit || tile == 0 ? 1 : 0.92))
        .opacity(isLit || tile == 0 ? 1 : agent.isInstalled ? 0.5 : 0.32)
        .frame(width: size, height: size)
        .animation(Motion.bounce, value: isLit)
        .animation(Motion.bounce, value: isLed)
        .animation(Motion.bounce, value: isRead)
    }
}

// MARK: What moves by itself

/// Light that goes from each agent to the Personal Agent, once that has read what they know.
private struct Streams: View {
    let lanes: [StreamsView.Lane]
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<StreamsView>(isStill: stillSky || reduceMotion, isPaused: isResting) { $0.lanes = lanes }
    }
}

final class StreamsView: LightsView {
    struct Lane: Equatable {
        var from: CGPoint
        var to: CGPoint
        var isOn: Bool

        /// All of them turn the same way, as what falls into a whirl does.
        var path: CGPath {
            let far = hypot(to.x - from.x, to.y - from.y), way = CGPoint(x: (to.x - from.x) / max(1, far), y: (to.y - from.y) / max(1, far))
            let path = CGMutablePath()
            path.move(to: from)
            path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2 - way.y * far * 0.24, y: (from.y + to.y) / 2 + way.x * far * 0.24))
            return path
        }
    }

    var lanes: [Lane] = [] {
        didSet {
            guard lanes != oldValue else { return }
            if lanes.count != oldValue.count { rebuild() }
            for (index, lane) in lanes.enumerated() {
                holders[index].opacity = lane.isOn ? 1 : 0
                // Whoever moved has a new way to go.
                if index >= oldValue.count || oldValue[index].path != lane.path { dots[index].forEach { $0.removeAllAnimations() } }
            }
        }
    }

    private var holders: [CALayer] = []
    private var dots: [[CALayer]] = []
    private static let seconds = 2.4, count = 9
    private static let lights: [Light] = [.green, .glacier, .violet]

    private func rebuild() {
        holders.forEach { $0.removeFromSuperlayer() }
        holders = lanes.map { _ in CALayer() }
        dots = holders.map { holder in
            layer?.addSublayer(holder)
            return (0..<Self.count).map { number in
                let dot = CALayer(), wide = number.isMultiple(of: 3) ? 6.0 : 4.0
                let color = Self.lights[number % Self.lights.count].layerColor()
                dot.bounds = CGRect(x: 0, y: 0, width: wide, height: wide)
                dot.cornerRadius = wide / 2
                dot.backgroundColor = color
                dot.shadowColor = color
                dot.shadowOpacity = 0.9
                dot.shadowRadius = 5
                dot.shadowOffset = .zero
                dot.opacity = 0
                holder.addSublayer(dot)
                return dot
            }
        }
    }

    override func place() {
        for (index, lane) in lanes.enumerated() where isStill {
            // A picture shows them on their way.
            for (number, dot) in dots[index].enumerated() {
                let share = (Double(number) + 0.5) / Double(Self.count), path = lane.path
                dot.position = path.point(at: share)
                dot.opacity = Float(sin(share * .pi))
            }
        }
    }

    override func move() {
        for (index, lane) in lanes.enumerated() where !isStill {
            for (number, dot) in dots[index].enumerated() where dot.animation(forKey: "way") == nil {
                let phase = CACurrentMediaTime() + Self.seconds * (Double(number) + Double(index) / 3) / Double(Self.count)
                let way = CAKeyframeAnimation(keyPath: "position")
                way.path = lane.path
                way.calculationMode = .paced
                way.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.8, 0.7)
                dot.repeats(way, every: Self.seconds, phase: phase, key: "way", at: .runs)
                let glow = CAKeyframeAnimation(keyPath: "opacity")
                glow.values = [0, 1, 1, 0]
                glow.keyTimes = [0, 0.3, 0.8, 1]
                dot.repeats(glow, every: Self.seconds, phase: phase, key: "glow", at: .runs)
                let shrinks = CAKeyframeAnimation(keyPath: "transform.scale")
                shrinks.values = [0.5, 1, 0.6]
                dot.repeats(shrinks, every: Self.seconds, phase: phase, key: "shrinks", at: .runs)
            }
        }
    }
}

private extension CGPath {
    /// Where one is after that share of a curve with a single bend.
    func point(at share: CGFloat) -> CGPoint {
        var found = CGPoint.zero, start = CGPoint.zero
        // The three points of the curve pull by these.
        let pulls: [CGFloat] = [(1 - share) * (1 - share), 2 * (1 - share) * share, share * share]
        applyWithBlock { step in
            let points = step.pointee.points
            if step.pointee.type == .moveToPoint { start = points[0] }
            guard step.pointee.type == .addQuadCurveToPoint else { return }
            for (point, pull) in zip([start, points[0], points[1]], pulls) { (found.x, found.y) = (found.x + point.x * pull, found.y + point.y * pull) }
        }
        return found
    }
}

/// The light around the Personal Agent while it thinks about someone: it breathes.
private struct MindGlow: View {
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<MindGlowView>(isStill: stillSky || reduceMotion, isPaused: isResting) { $0.strength = theme.glow }
    }
}

private final class MindGlowView: LightsView {
    private let light = CAGradientLayer()

    var strength = 1.0 {
        didSet {
            light.colors = [Light.violet.layerColor(0.62 * strength), Light.pink.layerColor(0.26 * strength), Light.violet.layerColor(0.08 * strength), Light.violet.layerColor(0)]
        }
    }

    override func build() {
        light.type = .radial
        light.locations = [0, 0.38, 0.68, 1]
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        layer?.addSublayer(light)
    }

    override func place() {
        light.bounds = bounds
        light.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override func move() {
        guard !isStill else { return light.removeAllAnimations() }
        guard light.animation(forKey: "breath") == nil else { return }
        for (path, values) in [("transform.scale", [0.82, 1.06, 0.82]), ("opacity", [0.66, 1, 0.66])] {
            let breath = CAKeyframeAnimation(keyPath: path)
            breath.values = values
            breath.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            light.repeats(breath, every: 2.8, phase: CACurrentMediaTime(), key: path == "opacity" ? "breath" : "size", at: .breathes)
        }
    }
}
