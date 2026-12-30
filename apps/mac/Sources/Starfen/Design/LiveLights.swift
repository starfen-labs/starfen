import AppKit
import QuartzCore
import SwiftUI

// The lights of an agent at work are moved by their layers, at the pace of the screen. They go on evenly
// while the app itself is busy with what the agent just did.

extension Light {
    /// The color for a layer, as see-through as asked.
    func layerColor(_ opacity: Double = 1) -> CGColor {
        let (red, green, blue) = parts
        return CGColor(srgbRed: red, green: green, blue: blue, alpha: opacity)
    }
}

extension Theme {
    /// The colors that a talk goes in when it is begun afresh, such as those of the sky it is under.
    func leaving(_ light: Light) -> [CGColor] {
        let strength = sky == .night ? 0.3 : 0.32
        return [light.layerColor(strength), Light.glacier.layerColor(strength * 0.8)]
    }
}

/// A view that is made of layers alone, and only to look at.
class LayersView: NSView {
    override required init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        build()
    }

    required init?(coder: NSCoder) { nil }

    /// Counted from the top, as the shapes are that SwiftUI gives it.
    override var isFlipped: Bool { true }

    /// It is nothing to click: whatever it lies on gets the click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
    }

    /// Makes the layers, once.
    func build() {}
    /// Puts the layers where the view's room has them.
    func place() {}
}

/// A view of layers that move by themselves. It holds still for a picture, and stops while nobody looks.
class LightsView: LayersView {
    /// Whether it shows one moment only: for a picture, or for whoever wants nothing to move.
    var isStill = false
    var isPaused = false {
        didSet { if isPaused != oldValue { hold() } }
    }

    override func layout() {
        super.layout()
        move()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: .lightsPace, object: nil)
        guard window != nil else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(pace), name: .lightsPace, object: nil)
        // A layer that leaves a window loses what moved it.
        move()
    }

    /// The Mac begins to save power, or has enough of it again.
    @objc private func pace() { layer?.goesOn(at: SkyRest.savesPower ? 0.5 : 2) }

    /// Starts what moves, from wherever it is now.
    func move() {}

    /// Stops the layers at the moment they are at, or lets them go on from it.
    private func hold() {
        guard let layer else { return }
        if isPaused {
            let moment = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = moment
        } else {
            let moment = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - moment
        }
    }
}

/// Puts a view of lights among SwiftUI's own, and tells it how it is set each time that changes.
struct Lights<Lit: LightsView>: NSViewRepresentable {
    var isStill: Bool
    var isPaused: Bool
    var set: (Lit) -> Void

    func makeNSView(context: Context) -> Lit { Lit(frame: .zero) }

    func updateNSView(_ view: Lit, context: Context) {
        view.isStill = isStill
        set(view)
        view.needsLayout = true
        view.isPaused = isPaused
    }
}

/// How many pictures a second something is worth that moves without end. For each of them the system puts the window
/// together anew, which takes most of the power that such a light costs. So it gets as many as the eye needs.
enum Pace: Float {
    /// It is small and quick, and goes a long way.
    case runs = 60
    /// It is soft, and goes from one place to another.
    case moves = 30
    /// It only gets lighter and darker, or a little larger and smaller.
    case breathes = 20
    /// The same, and it is no larger than a letter.
    case glows = 10
}

extension CAAnimation {
    /// While the Mac saves power, half of that has to do.
    func goes(at pace: Pace) {
        let most = SkyRest.savesPower ? pace.rawValue / 2 : pace.rawValue
        preferredFrameRateRange = CAFrameRateRange(minimum: most / 2, maximum: most, preferred: most)
    }
}

extension Notification.Name {
    /// The lights go at another pace from now on.
    static let lightsPace = Notification.Name("starfen.lightsPace")
}

extension CALayer {
    /// Has all that moves in it without end go on from where it is, with that many times as many pictures.
    fileprivate func goesOn(at share: Float) {
        for key in animationKeys() ?? [] {
            guard let going = animation(forKey: key), going.repeatCount == .infinity, let next = going.copy() as? CAAnimation else { continue }
            let most = going.preferredFrameRateRange.maximum * share
            next.preferredFrameRateRange = CAFrameRateRange(minimum: most / 2, maximum: most, preferred: most)
            add(next, forKey: key)
        }
        // What lies in it and moves by itself is told on its own.
        for part in (sublayers ?? []) + (mask.map { [$0] } ?? []) where !(part.delegate is LightsView) { part.goesOn(at: share) }
    }

    /// Changes a value again and again, from the moment that `phase` seconds of it are over.
    func repeats(_ animation: CAPropertyAnimation, every seconds: Double, phase: Double, key: String, at pace: Pace = .moves) {
        animation.duration = seconds
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.goes(at: pace)
        animation.beginTime = convertTime(CACurrentMediaTime(), from: nil) - phase.truncatingRemainder(dividingBy: seconds)
        add(animation, forKey: key)
    }
}

// MARK: Small signs

/// Bars that go up and down, each at a pace of its own.
final class BarsView: LightsView {
    struct Bar: Equatable {
        /// How long it takes up and down, and how far into that it begins.
        var period: Double
        var delay: Double
    }

    var bars: [Bar] = [] {
        didSet {
            guard bars != oldValue else { return }
            lines.forEach { $0.removeFromSuperlayer() }
            lines = bars.map { _ in CAGradientLayer() }
            lines.forEach { layer?.addSublayer($0) }
        }
    }
    var colors: [CGColor] = []
    var glow: CGColor?
    var gap: CGFloat = 2
    /// The moment that a picture shows.
    var stillAt = 0.0
    private var lines: [CAGradientLayer] = []
    private static let key = "swing"

    override func place() {
        for (index, line) in lines.enumerated() {
            let box = CGRect(x: CGFloat(index) * (3 + gap), y: 0, width: 3, height: high)
            line.transform = CATransform3DIdentity
            line.frame = box.offsetBy(dx: 0, dy: (bounds.height - high) / 2)
            line.cornerRadius = 1.5
            line.colors = colors.count == 1 ? colors + colors : colors
            if let glow {
                line.shadowColor = glow
                line.shadowOpacity = 1
                line.shadowRadius = 3
                line.shadowOffset = .zero
                line.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: box.size), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            }
            line.setAffineTransform(CGAffineTransform(scaleX: 1, y: Self.least + (Self.most - Self.least) * swing(of: bars[index], at: stillAt)))
        }
    }

    /// How high a bar is before it swings, and between which shares of that it does.
    var high: CGFloat = 12
    private static let least = 0.35, most = 1.1

    private func swing(of bar: Bar, at time: Double) -> Double { 0.5 - 0.5 * cos((time + bar.delay) / bar.period * 2 * .pi) }

    override func move() {
        for (index, line) in lines.enumerated() {
            guard !isStill else {
                line.removeAnimation(forKey: Self.key)
                continue
            }
            guard line.animation(forKey: Self.key) == nil else { continue }
            let up = CAKeyframeAnimation(keyPath: "transform.scale.y")
            up.values = [Self.least, Self.most, Self.least]
            up.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
            line.repeats(up, every: bars[index].period, phase: CACurrentMediaTime() + bars[index].delay, key: Self.key)
        }
    }
}

/// A ring of which a part is lit and goes round: something waits.
final class TurningView: LightsView {
    var color: CGColor?
    var track: CGColor?
    /// How thick the ring is, and how far its middle is from the edge.
    var thick: CGFloat = 2.2
    var inset: CGFloat = 2
    private let back = CAShapeLayer(), arc = CAShapeLayer()
    private static let key = "turn"

    override func build() {
        for ring in [back, arc] {
            ring.fillColor = nil
            layer?.addSublayer(ring)
        }
        arc.lineCap = .round
        arc.strokeEnd = 0.31
    }

    override func place() {
        for ring in [back, arc] {
            ring.frame = bounds
            ring.lineWidth = thick
            ring.path = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
        }
        (back.strokeColor, arc.strokeColor) = (track, color)
    }

    override func move() {
        guard !isStill else { return arc.removeAnimation(forKey: Self.key) }
        guard arc.animation(forKey: Self.key) == nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        (turn.fromValue, turn.toValue) = (0, 2 * Double.pi)
        arc.repeats(turn, every: 2.4, phase: 0, key: Self.key)
    }
}

/// A glint of light that goes from left to right, again and again.
final class GlintView: LightsView {
    private let glint = CAGradientLayer()
    private var wide: CGFloat = 0
    private static let key = "glint"
    /// How long it takes from one end to the other.
    private static let seconds = 2.38

    var color: CGColor = .white {
        didSet { glint.colors = [color.copy(alpha: 0) ?? .clear, color, color.copy(alpha: 0) ?? .clear] }
    }

    override func build() {
        glint.startPoint = CGPoint(x: 0, y: 0.5)
        glint.endPoint = CGPoint(x: 1, y: 0.5)
        glint.anchorPoint = .zero
        layer?.addSublayer(glint)
    }

    override func place() {
        glint.bounds = CGRect(x: 0, y: 0, width: max(40, bounds.width * 0.45), height: bounds.height)
        // The moment 3.2 of a sky that stands still.
        glint.position = CGPoint(x: isStill ? bounds.width * 0.05 : -glint.bounds.width, y: 0)
    }

    override func move() {
        guard !isStill, bounds.width > 0 else { return glint.removeAnimation(forKey: Self.key) }
        guard wide != bounds.width || glint.animation(forKey: Self.key) == nil else { return }
        wide = bounds.width
        let pass = CABasicAnimation(keyPath: "position.x")
        pass.fromValue = -0.5 * wide
        pass.toValue = 1.1 * wide
        glint.repeats(pass, every: Self.seconds, phase: CACurrentMediaTime(), key: Self.key)
    }
}

/// The three rounds of a thought, which light up one after the other.
final class ThoughtView: LightsView {
    private let rounds = ThoughtMark.rounds.map { _ in CALayer() }
    private static let key = "glow"
    /// How long it takes until a round lights up again.
    private static let seconds = 2 * Double.pi / 3.4

    var color: CGColor = .white { didSet { rounds.forEach { $0.backgroundColor = color } } }

    override func build() { rounds.forEach { layer?.addSublayer($0) } }

    override func place() {
        let unit = bounds.width / 24
        for (index, layer) in rounds.enumerated() {
            let round = ThoughtMark.rounds[index]
            layer.frame = CGRect(x: (round.x - round.radius) * unit, y: (round.y - round.radius) * unit, width: round.radius * 2 * unit, height: round.radius * 2 * unit)
            layer.cornerRadius = round.radius * unit
            layer.opacity = isStill ? Float(ThoughtMark.glow(of: index, at: 3.2)) : 1
        }
    }

    override func move() {
        for (index, layer) in rounds.enumerated() {
            guard !isStill else {
                layer.removeAnimation(forKey: Self.key)
                continue
            }
            guard layer.animation(forKey: Self.key) == nil else { continue }
            let glow = CAKeyframeAnimation(keyPath: "opacity")
            glow.values = (0...24).map { ThoughtMark.glow(of: index, at: Self.seconds * Double($0) / 24) }
            layer.repeats(glow, every: Self.seconds, phase: CACurrentMediaTime(), key: Self.key, at: .breathes)
        }
    }
}

/// A light that breathes: it goes from one strength to another and back.
final class BreathView: LightsView {
    private let dot = CALayer()
    private static let key = "breath"
    /// How weak it gets, and how long it takes until then.
    var least = 0.55
    var seconds = 1.1
    /// Whether it is only on and off, as a caret is.
    var blinks = false

    var color: CGColor = .white {
        didSet {
            dot.backgroundColor = color
            dot.shadowColor = color
        }
    }
    var glow: CGFloat = 0

    override func build() { layer?.addSublayer(dot) }

    override func place() {
        dot.frame = bounds
        dot.cornerRadius = blinks ? 0 : min(bounds.width, bounds.height) / 2
        dot.shadowOffset = .zero
        dot.shadowRadius = glow
        dot.shadowOpacity = glow > 0 ? 0.8 : 0
        dot.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        dot.opacity = isStill && !blinks ? 0.7 : 1
    }

    override func move() {
        guard !isStill else { return dot.removeAnimation(forKey: Self.key) }
        guard dot.animation(forKey: Self.key) == nil else { return }
        let breath = CAKeyframeAnimation(keyPath: "opacity")
        if blinks {
            breath.values = [1, 0]
            breath.keyTimes = [0, 0.5, 1]
            breath.calculationMode = .discrete
        } else {
            breath.values = [1, least, 1]
            breath.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        }
        dot.repeats(breath, every: seconds * 2, phase: blinks ? 0 : CACurrentMediaTime(), key: Self.key, at: blinks ? .breathes : .glows)
    }
}

/// Three bars that move while an agent works.
struct Equalizer: View {
    var light: Light = .green
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<BarsView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
            view.bars = [0.9, 0.3, 0.6].map { .init(period: 1.15, delay: $0) }
            view.colors = [light.layerColor()]
            view.glow = light.layerColor(0.7)
            view.stillAt = 0.4
        }
        .frame(width: 13, height: 14)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Twelve bars that move with a voice.
struct Wave: View {
    let isStill: Bool

    private static let bars: [BarsView.Bar] = (0..<12).map { index in
        .init(period: index % 4 == 3 ? 1.3 : index % 3 == 2 ? 0.8 : 1, delay: index % 5 == 4 ? 0.75 : index % 3 == 0 ? 0.55 : index % 3 == 2 ? 0.2 : 0)
    }

    var body: some View {
        Lights<BarsView>(isStill: isStill, isPaused: false) { view in
            view.high = 34
            view.gap = 3
            view.bars = Wave.bars
            view.colors = [Light.violet.layerColor(), Light.glacier.layerColor()]
            view.stillAt = 0.3
        }
        .frame(width: 69, height: 34)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Words that a glint of light passes over, again and again: they tell of something that goes on.
struct Shimmer: View {
    let text: String
    var font: Font = .ui(13, .medium)
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let words = Text(text).font(font)
        words.lineLimit(1).truncationMode(.middle)
            .foregroundStyle(theme.text.opacity(0.62))
            .overlay {
                Lights<GlintView>(isStill: stillSky || reduceMotion, isPaused: isResting) { $0.color = NSColor(theme.text).cgColor }
                    .mask(words.lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading))
                    .allowsHitTesting(false)
            }
    }
}

/// The sign of someone who thinks right now.
struct LiveThought: View {
    var size: CGFloat = 15
    var light: Light = .violet
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<ThoughtView>(isStill: stillSky || reduceMotion, isPaused: isResting) { $0.color = NSColor(theme.text(light)).cgColor }
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A light that breathes: something goes on.
struct PulseDot: View {
    var light: Light = .green
    var size: CGFloat = 7
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<BreathView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
            view.color = light.layerColor()
            view.glow = 4
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Where something is being written: a block that blinks.
struct Caret: View {
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting

    var body: some View {
        Lights<BreathView>(isStill: stillSky, isPaused: isResting) { view in
            view.color = Light.green.layerColor()
            view.blinks = true
            view.seconds = 0.5
        }
        .frame(width: 6, height: 13)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Around a shape

/// Light that goes around the edge of a shape.
final class RimView: LightsView {
    private let ring = CALayer()
    private let edge = CAShapeLayer()
    private let sweep = CAGradientLayer()
    private var turns: Double = 0
    private static let key = "turn"

    /// The line that the light runs along, in a room of the view's size.
    var outline: (CGRect) -> CGPath = { CGPath(rect: $0, transform: nil) }
    var width: CGFloat = 1.5
    /// How long one turn takes.
    var seconds: Double = 5

    override func build() {
        sweep.type = .conic
        sweep.startPoint = CGPoint(x: 0.5, y: 0.5)
        sweep.endPoint = CGPoint(x: 0.5, y: 0)
        sweep.locations = [0, 0.16, 0.3, 0.5, 1]
        edge.fillColor = nil
        edge.strokeColor = .white
        ring.mask = edge
        ring.addSublayer(sweep)
        layer?.addSublayer(ring)
    }

    /// Its two colors. A change of them comes softly, unless it is the first.
    func color(_ first: Light, _ second: Light, softly: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!softly)
        CATransaction.setAnimationDuration(0.5)
        sweep.colors = [first.layerColor(0), first.layerColor(0.95), second.layerColor(0.7), second.layerColor(0), first.layerColor(0)]
        CATransaction.commit()
    }

    override func place() {
        ring.frame = bounds
        edge.frame = bounds
        edge.path = outline(bounds)
        edge.lineWidth = width
        // As wide as the shape is from corner to corner, so that it covers the shape however it is turned.
        let side = hypot(bounds.width, bounds.height) + 2
        sweep.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        sweep.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override func move() {
        if isStill {
            sweep.removeAnimation(forKey: RimView.key)
            sweep.setAffineTransform(CGAffineTransform(rotationAngle: 3.9))
            turns = 0
            return
        }
        guard turns != seconds || sweep.animation(forKey: RimView.key) == nil else { return }
        // From where it is: a change of pace doesn't make it jump.
        let angle = (sweep.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double) ?? 0
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = angle
        turn.toValue = angle + 2 * Double.pi
        turn.duration = seconds
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.goes(at: .moves)
        sweep.add(turn, forKey: RimView.key)
        turns = seconds
    }
}

private struct RimLight: NSViewRepresentable {
    var outline: (CGRect) -> CGPath
    var lights: [Light]
    var pace: Double
    var width: CGFloat
    var isStill: Bool
    var isPaused: Bool

    final class Coordinator {
        var lights: [Light]?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> RimView { RimView() }

    func updateNSView(_ view: RimView, context: Context) {
        view.outline = outline
        view.width = width
        view.seconds = 360 / (70 * pace)
        view.isStill = isStill
        if context.coordinator.lights != lights, lights.count == 2 {
            view.color(lights[0], lights[1], softly: context.coordinator.lights != nil)
            context.coordinator.lights = lights
        }
        view.needsLayout = true
        view.move()
        view.isPaused = isPaused
    }
}

/// Light that goes around a shape: something in it is alive.
struct LiveRim<S: InsettableShape>: View {
    let shape: S
    /// Its two colors, and how fast it goes around: 1 is a turn in five seconds.
    var lights: [Light]
    var pace: Double
    var width: CGFloat
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(shape: S, phase: Phase, width: CGFloat = 1.5) {
        self.init(shape: shape, lights: [phase.lights.0, phase.lights.1], pace: phase.pace, width: width)
    }

    init(shape: S, lights: [Light], pace: Double = 1, width: CGFloat = 1.5) {
        self.shape = shape
        self.lights = lights
        self.pace = pace
        self.width = width
    }

    var body: some View {
        RimLight(
            outline: { shape.inset(by: width / 2).path(in: $0).cgPath }, lights: lights, pace: pace, width: width,
            isStill: stillSky || reduceMotion, isPaused: isResting
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Down a thread

/// Light that falls down a line, one piece of it after the other, however long the line is.
final class ThreadView: LightsView {
    private let stream = CAReplicatorLayer()
    private let drop = CALayer()
    private let glow = CAGradientLayer()
    private let core = CAGradientLayer()
    private var falls: Double = 0
    private static let key = "fall"
    /// How long one piece of light is, and how far it is to the next.
    private static let long: CGFloat = 64
    private static let apart: CGFloat = 230

    /// How many points it falls in a second.
    var speed: Double = 110

    override func build() {
        layer?.masksToBounds = true
        for (band, wide) in [(glow, CGFloat(7)), (core, CGFloat(2))] {
            band.startPoint = CGPoint(x: 0.5, y: 0)
            band.endPoint = CGPoint(x: 0.5, y: 1)
            band.frame = CGRect(x: -wide / 2, y: 0, width: wide, height: ThreadView.long)
            band.cornerRadius = wide / 2
            drop.addSublayer(band)
        }
        drop.anchorPoint = .zero
        drop.bounds = CGRect(x: 0, y: 0, width: 0, height: ThreadView.long)
        stream.instanceTransform = CATransform3DMakeTranslation(0, ThreadView.apart, 0)
        stream.addSublayer(drop)
        layer?.addSublayer(stream)
    }

    func color(_ first: Light, _ second: Light, softly: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!softly)
        CATransaction.setAnimationDuration(0.5)
        core.colors = [second.layerColor(0), first.layerColor(1), first.layerColor(0)]
        glow.colors = [second.layerColor(0), first.layerColor(0.34), first.layerColor(0)]
        CATransaction.commit()
    }

    override func place() {
        stream.frame = bounds
        stream.instanceCount = Int(((bounds.height + ThreadView.long) / ThreadView.apart).rounded(.up)) + 1
        drop.position.x = bounds.midX
        if isStill { drop.position.y = min(bounds.height * 0.45, ThreadView.apart * 0.4) - ThreadView.long / 2 }
    }

    override func move() {
        if isStill {
            drop.removeAnimation(forKey: ThreadView.key)
            falls = 0
            return
        }
        guard falls != speed || drop.animation(forKey: ThreadView.key) == nil else { return }
        // Every piece takes the place of the one before it, so it goes on from wherever it is.
        let from = drop.presentation()?.position.y ?? -ThreadView.long
        let fall = CABasicAnimation(keyPath: "position.y")
        fall.fromValue = from
        fall.toValue = from + ThreadView.apart
        fall.duration = ThreadView.apart / max(1, speed)
        fall.repeatCount = .infinity
        fall.isRemovedOnCompletion = false
        fall.goes(at: .moves)
        drop.add(fall, forKey: ThreadView.key)
        falls = speed
    }
}

private struct ThreadLight: NSViewRepresentable {
    var phase: Phase
    var isStill: Bool
    var isPaused: Bool

    final class Coordinator {
        var phase: Phase?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ThreadView { ThreadView() }

    func updateNSView(_ view: ThreadView, context: Context) {
        view.speed = 110 * phase.pace
        view.isStill = isStill
        if context.coordinator.phase != phase {
            view.color(phase.lights.0, phase.lights.1, softly: context.coordinator.phase != nil)
            context.coordinator.phase = phase
        }
        view.needsLayout = true
        view.move()
        view.isPaused = isPaused
    }
}

/// Light that runs down the thread of what an agent does right now: from what was asked, past every step,
/// to where it is. One of them is enough for all the lines.
struct LiveThread: View {
    var phase: Phase
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ThreadLight(phase: phase, isStill: stillSky || reduceMotion, isPaused: isResting)
            .frame(width: Rail.width)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: Inside a shape

/// A small aurora: soft lights that drift through a shape, each at its own pace.
final class GlowView: LightsView {
    private let room = CALayer()
    private let clip = CAShapeLayer()
    private let lights = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private var began: CFTimeInterval?
    private var placed = CGSize.zero
    private static let key = "drift"
    /// How long each light takes from one side to the other, and where on its way it begins.
    private static let ways: [(seconds: Double, begins: Double)] = [(5.6, 0.7), (7.9, 3.1), (10.3, 6.4)]

    var outline: (CGRect) -> CGPath = { CGPath(rect: $0, transform: nil) }
    /// How large the lights are for the room: 1 fills a bubble, less leaves a large room its dark.
    var reach: CGFloat = 1

    override func build() {
        for light in lights {
            light.type = .radial
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 1)
            light.locations = [0, 0.55, 1]
            room.addSublayer(light)
        }
        clip.fillColor = .white
        room.mask = clip
        layer?.addSublayer(room)
    }

    /// Its two colors, and how strong they are: light on a dark sky is stronger than on a bright one.
    func color(_ first: Light, _ second: Light, strength: Double, softly: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!softly)
        CATransaction.setAnimationDuration(0.6)
        for (index, light) in lights.enumerated() {
            let one = index == 1 ? second : first
            let most = strength * (index == 1 ? 1 : 0.82)
            light.colors = [one.layerColor(most), one.layerColor(most * 0.42), one.layerColor(0)]
        }
        CATransaction.commit()
    }

    override func place() {
        room.frame = bounds
        clip.frame = bounds
        clip.path = outline(bounds)
        let high = bounds.height
        for (index, light) in lights.enumerated() {
            light.bounds = CGRect(x: 0, y: 0, width: reach * high * (3.6 - 0.5 * CGFloat(index)), height: reach * high * 2.1)
            light.position.y = high * [0.2, 0.86, 0.5][index]
            if isStill { light.position.x = bounds.width * [0.2, 0.62, 0.95][index] }
        }
    }

    override func move() {
        if isStill {
            for light in lights { light.removeAnimation(forKey: GlowView.key) }
            placed = .zero
            return
        }
        // Each light is told its way again when the room changes, and stays at the moment it was at.
        guard placed != bounds.size || lights[0].animation(forKey: GlowView.key) == nil, let layer, bounds.width > 0 else { return }
        placed = bounds.size
        let start = began ?? layer.convertTime(CACurrentMediaTime(), from: nil)
        began = start
        for (index, light) in lights.enumerated() {
            let way = GlowView.ways[index]
            let drift = CABasicAnimation(keyPath: "position.x")
            let (left, right) = (-0.12 * bounds.width, 1.12 * bounds.width)
            drift.fromValue = index == 1 ? right : left
            drift.toValue = index == 1 ? left : right
            drift.duration = way.seconds
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            drift.isRemovedOnCompletion = false
            drift.goes(at: .moves)
            drift.beginTime = start - way.begins
            light.add(drift, forKey: GlowView.key)
        }
    }
}

private struct GlowLight: NSViewRepresentable {
    var outline: (CGRect) -> CGPath
    var lights: [Light]
    var strength: Double
    var reach: CGFloat
    var isStill: Bool
    var isPaused: Bool

    final class Coordinator {
        var lights: [Light]?
        var strength = 0.0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> GlowView { GlowView() }

    func updateNSView(_ view: GlowView, context: Context) {
        view.outline = outline
        view.reach = reach
        view.isStill = isStill
        if context.coordinator.lights != lights || context.coordinator.strength != strength, lights.count == 2 {
            view.color(lights[0], lights[1], strength: strength, softly: context.coordinator.lights != nil)
            context.coordinator.lights = lights
            context.coordinator.strength = strength
        }
        view.needsLayout = true
        view.move()
        view.isPaused = isPaused
    }
}

/// A small aurora in whatever shape it is given. It is the sky's own light, come down to where an agent thinks.
struct LivingLight<S: Shape>: View {
    let shape: S
    var lights: [Light]
    /// How strong it is, where the sky doesn't say, and how large its lights are for the room.
    var strength: Double?
    var reach: CGFloat
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(shape: S, phase: Phase) {
        self.init(shape: shape, lights: [phase.lights.0, phase.lights.1])
    }

    init(shape: S, lights: [Light], strength: Double? = nil, reach: CGFloat = 1) {
        self.shape = shape
        self.lights = lights
        self.strength = strength
        self.reach = reach
    }

    var body: some View {
        GlowLight(
            outline: { shape.path(in: $0).cgPath }, lights: lights, strength: strength ?? (theme.sky == .night ? 0.5 : 0.42), reach: reach,
            isStill: stillSky || reduceMotion, isPaused: isResting
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
