import StarfenKit
import SwiftUI

/// Which things the Sky leaves lit.
enum SkyFilter: Hashable {
    case all, needsYou, working, done

    var standing: SkyMap.Standing? {
        switch self {
        case .all: nil
        case .needsYou: .needsYou
        case .working: .working
        case .done: .done
        }
    }
}

/// The design's own measures, 1400 by 830, brought to the size of the window.
nonisolated struct SkyFrame {
    let size: CGSize

    /// How large the cards are: a little smaller in a small window, never tiny.
    var scale: CGFloat { min(1.12, max(0.74, min(size.width / 1400, size.height / 830))) }

    func x(_ value: CGFloat) -> CGFloat { value * size.width / 1400 }
    func y(_ value: CGFloat) -> CGFloat { value * size.height / 830 }

    /// The horizon is the top of a wide circle: how high it is at a place of the design.
    func horizon(_ value: CGFloat) -> CGFloat {
        y(2110 - (1400 * 1400 - (value - 700) * (value - 700)).squareRoot())
    }

    /// The same at a place of the window.
    func ground(at place: CGFloat) -> CGFloat { horizon(place * 1400 / max(1, size.width)) }

    /// The middle of the Personal Agent's orb, and of the user's own light.
    var fen: CGPoint { CGPoint(x: size.width / 2, y: y(308) + 64 * scale) }
    var you: CGPoint { CGPoint(x: size.width / 2, y: y(676) + 25 * scale) }

    struct Seat {
        var left: CGFloat, top: CGFloat, width: CGFloat
        /// How far down a thread meets the card.
        var meets: CGFloat
        /// How the card is turned, how much it moves with the pointer, and how slowly it floats.
        var turn: Double, tilt: Double, depth: CGFloat, floats: Double
    }

    func seat(_ slot: SkyMap.Slot) -> Seat {
        switch slot {
        case .upperLeft: Seat(left: 64, top: 124, width: 300, meets: 112, turn: 10, tilt: 2, depth: 30, floats: 7.5)
        case .lowerLeft: Seat(left: 104, top: 484, width: 262, meets: 90, turn: 10, tilt: -2, depth: 14, floats: 9)
        case .upperRight: Seat(left: 1040, top: 112, width: 296, meets: 112, turn: -10, tilt: 2, depth: 24, floats: 8.2)
        case .lowerRight: Seat(left: 1010, top: 458, width: 304, meets: 108, turn: -10, tilt: -2, depth: 36, floats: 6.4)
        }
    }

    /// Where a card's upper left corner is, once it has its size.
    func origin(of slot: SkyMap.Slot) -> CGPoint {
        let seat = seat(slot)
        return CGPoint(x: slot.isRight ? x(seat.left + seat.width) - seat.width * scale : x(seat.left), y: y(seat.top))
    }

    /// Where a thread meets a card: on the side that faces the middle.
    func anchor(of slot: SkyMap.Slot) -> CGPoint {
        let seat = seat(slot), origin = origin(of: slot)
        return CGPoint(x: slot.isRight ? origin.x - 2 : origin.x + seat.width * scale + 2, y: origin.y + seat.meets * scale)
    }
}

nonisolated extension SkyMap.Slot {
    var isRight: Bool { self == .upperRight || self == .lowerRight }
    var isUpper: Bool { self == .upperLeft || self == .upperRight }
}

/// A line between two things in the Sky: who gave what to whom, who waits, who looks on.
struct SkyThread: Identifiable {
    /// What a line tells. All of them are thin and whole.
    enum Line {
        /// It is as it is.
        case plain
        /// It tells of something by the way, and fades towards both of its ends.
        case quiet
        /// Something goes on along it: a light runs from its one end to the other.
        case live

        /// How long that light takes for the way.
        var seconds: Double { self == .live ? 2.5 : 0 }
    }

    var id: String
    var from: CGPoint
    var to: CGPoint
    /// How it bends: where its two handles are, as parts of the way across and down.
    var bend: (CGFloat, CGFloat, CGFloat, CGFloat) = (0.3, 0.18, 0.62, 0.85)
    var colors: [Color]
    var line: Line = .plain
    var width: CGFloat = 2
    var opacity: Double = 1
    var glow: CGFloat = 0
    var label = ""
    var labelColor: Color = Brand.violet
    var standing: SkyMap.Standing?

    private var handles: (CGPoint, CGPoint) {
        let x = to.x - from.x, y = to.y - from.y
        return (CGPoint(x: from.x + x * bend.0, y: from.y + y * bend.1), CGPoint(x: from.x + x * bend.2, y: from.y + y * bend.3))
    }

    var path: Path {
        var path = Path()
        path.move(to: from)
        path.addCurve(to: to, control1: handles.0, control2: handles.1)
        return path
    }

    /// The middle of the line, where its words are.
    var middle: CGPoint { point(at: 0.5) }

    /// Where it is after a part of its way.
    private func point(at part: CGFloat) -> CGPoint {
        let (first, second) = handles, rest = 1 - part
        let (a, b, c, d) = (rest * rest * rest, 3 * rest * rest * part, 3 * rest * part * part, part * part * part)
        return CGPoint(x: a * from.x + b * first.x + c * second.x + d * to.x, y: a * from.y + b * first.y + c * second.y + d * to.y)
    }

    /// How long the way along it is.
    var length: CGFloat {
        let steps = 24
        return (0..<steps).reduce(0) { sum, step in
            let here = point(at: CGFloat(step) / CGFloat(steps)), next = point(at: CGFloat(step + 1) / CGFloat(steps))
            return sum + hypot(next.x - here.x, next.y - here.y)
        }
    }
}

/// The rings, the ground and the threads of the Sky, drawn in two pictures. Along some of the threads a light runs.
struct SkyThreads: View {
    let threads: [SkyThread]
    /// What the threads go to.
    let places: [SkyMap.Place]
    let filter: SkyFilter
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moves = !stillSky && !reduceMotion
        ZStack {
            ground
            // Threads that go elsewhere now, or that nobody asked about, give way to how they were.
            lines(moves: moves).turns([AnyHashable(places), AnyHashable(filter), AnyHashable(moves)])
            if moves {
                ForEach(threads.filter { $0.line == .live }) { thread in
                    RunningLight(thread: thread).opacity(thread.opacity * (isDim(thread) ? 0.2 : 1))
                }
            }
        }
    }

    private func isDim(_ thread: SkyThread) -> Bool { filter.standing != nil && thread.standing != filter.standing }

    private var ground: some View {
        let theme = theme
        return Canvas { context, size in
            var sky = context
            sky.scaleBy(x: size.width / 1400, y: size.height / 830)
            let turned = CGAffineTransform(translationX: 700, y: 372).rotated(by: -7 * .pi / 180).translatedBy(x: -700, y: -372)
            for (width, height) in [(250.0, 104.0), (430.0, 190.0), (640.0, 290.0)] {
                let ring = Path(ellipseIn: CGRect(x: 700 - width, y: 372 - height, width: width * 2, height: height * 2)).applying(turned)
                sky.stroke(ring, with: .color(theme.ink.opacity(0.075)), lineWidth: 1)
            }
            // The ground that the user stands on. Their devices are under it.
            let ground = Path(ellipseIn: CGRect(x: -700, y: 710, width: 2800, height: 2800))
            sky.fill(ground, with: .color(theme.base.opacity(0.55)))
            sky.fill(ground, with: .radialGradient(Gradient(colors: [Brand.glacier.opacity(0.3), Brand.glacier.opacity(0)]), center: CGPoint(x: 700, y: 724), startRadius: 0, endRadius: 520))
            let horizon = Gradient(stops: [
                .init(color: Brand.glacier.opacity(0), location: 0), .init(color: Brand.glacier, location: 0.3),
                .init(color: theme.sky == .night ? .white : Brand.glacier, location: 0.5),
                .init(color: Brand.violet, location: 0.7), .init(color: Brand.violet.opacity(0), location: 1),
            ])
            sky.stroke(ground, with: .linearGradient(horizon, startPoint: CGPoint(x: 150, y: 0), endPoint: CGPoint(x: 1250, y: 0)), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func lines(moves: Bool) -> some View {
        let theme = theme
        return Canvas { context, _ in
            for thread in threads {
                let isDim = isDim(thread), first = thread.colors.first ?? theme.ink
                // A line that a light runs along steps back for it. Where nothing moves, it glows as a whole.
                let isLit = thread.line == .live && moves
                let shading: GraphicsContext.Shading
                if thread.line == .quiet {
                    let ends = Gradient(stops: [
                        .init(color: first.opacity(0), location: 0), .init(color: first, location: 0.24),
                        .init(color: first, location: 0.76), .init(color: first.opacity(0), location: 1),
                    ])
                    shading = .linearGradient(ends, startPoint: thread.from, endPoint: thread.to)
                } else if thread.colors.count > 1 {
                    shading = .linearGradient(Gradient(colors: thread.colors), startPoint: thread.from, endPoint: thread.to)
                } else {
                    shading = .color(first)
                }
                var layer = context
                layer.opacity = thread.opacity * (thread.line == .quiet ? 0.5 : isLit ? 0.55 : 1) * (isDim ? 0.2 : 1)
                if thread.glow > 0, !isDim, !isLit {
                    var glow = layer
                    glow.opacity = 0.6 * theme.glow
                    glow.addFilter(.blur(radius: 5))
                    glow.stroke(thread.path, with: shading, style: StrokeStyle(lineWidth: thread.glow, lineCap: .round))
                }
                layer.stroke(thread.path, with: shading, style: StrokeStyle(lineWidth: thread.width, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
