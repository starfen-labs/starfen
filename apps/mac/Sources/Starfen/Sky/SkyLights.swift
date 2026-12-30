import AppKit
import SwiftUI

// What moves in the Sky all the time is moved by its layers, so that the map costs the app nothing while it is open.

/// A light that runs along a line again and again, with a tail that fades behind it.
final class RunView: LightsView {
    struct Line: Equatable {
        var path: CGPath
        var color: CGColor
        /// How thick the light is, and how long the way is that it goes.
        var width: CGFloat
        var length: CGFloat
        /// How long it takes for the way, and how much of that it sets out after the others.
        var seconds: Double
        var beat: Double
        /// Whether a second light follows half a way behind, as on a long line.
        var isDouble: Bool
    }

    /// The light and its tail are so many pieces that follow each other, each fainter than the one before it.
    private static let pieces = 14
    private static let halo: CGFloat = 5
    private static let (runs, shows) = ("runs", "shows")
    private let lights = CAReplicatorLayer()
    private let tail = CAReplicatorLayer()
    private let piece = CALayer()
    private var running: Line?
    private var drawn: [CGFloat] = []
    var line: Line?

    override func build() {
        // A piece that hasn't set out yet is at no place of the line, so it isn't seen.
        piece.opacity = 0
        tail.instanceCount = Self.pieces
        tail.instanceAlphaOffset = -1 / Float(Self.pieces)
        tail.addSublayer(piece)
        lights.addSublayer(tail)
        layer?.addSublayer(lights)
    }

    /// How far the pieces are from each other: the tail is a tenth to a third of the way, and best 110 points.
    private func step(of line: Line) -> CGFloat {
        min(0.34, max(0.1, 110 / max(1, line.length))) * line.length / CGFloat(Self.pieces)
    }

    override func place() {
        guard let line else { return }
        (lights.frame, tail.frame) = (bounds, bounds)
        lights.instanceCount = line.isDouble ? 2 : 1
        lights.instanceDelay = line.seconds / 2
        let step = step(of: line), scale = window?.backingScaleFactor ?? 2
        tail.instanceDelay = line.seconds * Double(step / max(1, line.length))
        let long = step * 1.7, look = [long, line.width, scale] + (line.color.components ?? [])
        piece.bounds = CGRect(x: 0, y: 0, width: long + 2 * Self.halo, height: line.width + 2 * Self.halo)
        guard look != drawn else { return }
        drawn = look
        piece.contents = Self.picture(of: line.color, long: long, thick: line.width, scale: scale)
        piece.contentsScale = scale
    }

    /// One piece: a short line with round ends, and the light around it.
    private static func picture(of color: CGColor, long: CGFloat, thick: CGFloat, scale: CGFloat) -> CGImage? {
        let width = Int(((long + 2 * halo) * scale).rounded(.up)), height = Int(((thick + 2 * halo) * scale).rounded(.up))
        let room = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let room else { return nil }
        room.scaleBy(x: scale, y: scale)
        room.setShadow(offset: .zero, blur: halo * 0.8 * scale, color: color.copy(alpha: 0.9))
        room.setFillColor(color)
        room.addPath(CGPath(roundedRect: CGRect(x: halo, y: halo, width: long, height: thick), cornerWidth: thick / 2, cornerHeight: thick / 2, transform: nil))
        room.fillPath()
        return room.makeImage()
    }

    override func move() {
        guard let line, !isStill else {
            running = nil
            return piece.removeAllAnimations()
        }
        guard running != line || piece.animation(forKey: Self.runs) == nil else { return }
        // It goes along the line at one pace, turned as the line is, and comes and goes softly at the ends.
        let way = CAKeyframeAnimation(keyPath: "position")
        way.path = line.path
        way.calculationMode = .paced
        way.rotationMode = .rotateAuto
        let show = CAKeyframeAnimation(keyPath: "opacity")
        show.values = [0, 1, 1, 0]
        show.keyTimes = [0, 0.12, 0.88, 1]
        // Where it is depends on the time alone, so a line that changes doesn't have it begin again.
        let phase = CACurrentMediaTime() + line.beat * line.seconds
        piece.repeats(way, every: line.seconds, phase: phase, key: Self.runs)
        piece.repeats(show, every: line.seconds, phase: phase, key: Self.shows)
        running = line
    }
}

/// The light on a thread of the Sky along which something goes on.
struct RunningLight: View {
    let thread: SkyThread
    @Environment(\.isResting) private var isResting

    var body: some View {
        Lights<RunView>(isStill: false, isPaused: isResting) { view in
            // Each sets out at a time of its own, so that they don't all run together.
            let beat = Double(thread.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 89) / 89
            view.line = RunView.Line(
                path: thread.path.cgPath, color: NSColor(thread.colors.last ?? .white).cgColor, width: thread.width * 2,
                length: thread.length, seconds: thread.line.seconds, beat: beat, isDouble: hypot(thread.to.x - thread.from.x, thread.to.y - thread.from.y) > 460
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A round light that grows while it fades a little, and comes back.
final class HaloView: LightsView {
    private let light = CAGradientLayer()
    var color = NSColor.white

    override func build() {
        light.type = .radial
        (light.startPoint, light.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
        light.locations = [0, 0.38, 0.66]
        layer?.addSublayer(light)
    }

    override func place() {
        light.frame = bounds
        light.colors = [0.42, 0.12, 0].map { color.withAlphaComponent(color.alphaComponent * $0).cgColor }
    }

    override func move() {
        guard !isStill else { return light.removeAllAnimations() }
        for (path, most) in [("transform.scale", 1.09), ("opacity", 0.75)] where light.animation(forKey: path) == nil {
            light.repeats(.toAndFro(path, to: most, from: 1), every: 5, phase: 0, key: path, at: .breathes)
        }
    }
}

/// Lets the group that it lies in rise a little and sink again, by the layer of that group.
final class FloatView: LightsView {
    private weak var group: CALayer?
    /// Since when it rises and sinks.
    private var beganAt: CFTimeInterval?
    private static let key = "floats"
    var seconds: Double = 8

    override var isPaused: Bool { didSet { if isPaused != oldValue { move() } } }

    override func move() {
        // The outermost of the views that are as wide as the card. One that is wider has more in it than that.
        var around = superview
        while let next = around?.superview, abs(next.bounds.width - bounds.width) < 1 { around = next }
        if around?.layer !== group { group?.removeAnimation(forKey: Self.key) }
        group = around?.layer
        guard let group, around !== superview else { return }
        guard !isStill, !isPaused else {
            let way = (group.presentation()?.position.y ?? group.position.y) - group.position.y
            group.removeAnimation(forKey: Self.key)
            beganAt = nil
            return group.glide(from: way)
        }
        guard group.animation(forKey: Self.key) == nil else { return }
        let rise = CAPropertyAnimation.toAndFro("position.y", to: -8, from: 0)
        rise.isAdditive = true
        // A card that is blurred or not any more gets another group. That one goes on from where the last one was.
        let now = CACurrentMediaTime(), began = beganAt ?? now
        beganAt = began
        group.repeats(rise, every: seconds, phase: now - began, key: Self.key, at: .breathes)
    }
}

extension CAPropertyAnimation {
    /// Goes softly from one value to another, and back.
    fileprivate static func toAndFro(_ path: String, to there: Double, from here: Double) -> CAKeyframeAnimation {
        let way = CAKeyframeAnimation(keyPath: path)
        way.values = [here, there, here]
        way.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        return way
    }
}

extension View {
    /// Rises a little and sinks again, once in so many seconds. It has to be a group of its own, such as one that is turned.
    func floats(every seconds: Double) -> some View { background(Floats(seconds: seconds)) }
}

private struct Floats: View {
    let seconds: Double
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<FloatView>(isStill: stillSky || reduceMotion, isPaused: isResting) { $0.seconds = seconds }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
