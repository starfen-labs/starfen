import AppKit
import StarfenKit
import SwiftUI

/// The Personal Agent, as it drew itself, in the mood it's in. Until it has, it's its emoji.
/// Whatever it turns into, it goes over to that softly: another mood, another look, or a look where there was none.
struct Orb: View {
    var emoji: String
    var size: CGFloat = 40
    var asleep = false
    /// Whether it is the agent as it is now. In what it said before, its face holds still and tells no mood.
    var isLive = true
    /// Nil where a part is looked at by itself, without the app around it.
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isPicture) private var isPicture
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mood: Mood = asleep ? .asleep : isLive ? model?.world.personal.mood ?? .resting : .resting
        let shown = model?.looks.shown(in: mood) ?? .emoji
        // It dims by itself only if it didn't draw how it sleeps.
        let isDim = asleep && !(shown.isDrawn && model?.looks.drewSleep == true)
        ZStack {
            switch shown {
            case .frames(let frames):
                Group {
                    if isPicture {
                        Image(decorative: frames.images[0], scale: 1).resizable().interpolation(.high)
                    } else {
                        Face(frames: frames, way: .init(isHeld: isResting || isDim, isStill: stillSky || reduceMotion || !isLive, isCalm: reduceMotion)).allowsHitTesting(false)
                    }
                }
                .frame(width: size, height: size)
                .transition(.turns)
            case .soon:
                Color.clear
            case .emoji:
                Group {
                    if emoji.isEmpty {
                        // One that hasn't chosen anything for itself yet stands as Starfen.
                        BrandMark(size: size * 0.84)
                    } else {
                        Text(emoji).font(.system(size: size * 0.8)).fixedSize()
                    }
                }
                .shadow(color: Brand.violet.opacity(0.55 * theme.glow), radius: size * 0.16)
                .id(emoji)
                .transition(.turns)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Motion.spring, value: shown.isDrawn ? "" : emoji + "\u{0}")
        .saturation(isDim ? 0.5 : 1)
        .opacity(isDim ? 0.7 : 1)
        .animation(.easeInOut(duration: 0.5), value: isDim)
        .frame(width: size, height: size)
    }
}

extension AnyTransition {
    /// For a face that takes the place of another: the one before shrinks away, and the new one springs up where it was.
    static var turns: AnyTransition {
        .asymmetric(
            insertion: .scale(scale: 0.45).combined(with: .opacity),
            removal: .scale(scale: 0.6).combined(with: .opacity).animation(.easeIn(duration: 0.18))
        )
    }
}

/// A look in one mood after the other, played by layers: nothing is drawn again for each of its moments.
private struct Face: NSViewRepresentable {
    let frames: Frames
    let way: FaceView.Way

    func makeNSView(context: Context) -> FaceView { FaceView() }
    func updateNSView(_ view: FaceView, context: Context) { view.show(frames, way) }
}

/// The view whose layer plays a round of a look, again and again. Every place that shows it is at the same moment of the round.
/// A change is let come to its end before the next, and then the latest counts. So nothing flickers when the agent does much at once.
final class FaceView: NSView {
    /// How it plays.
    struct Way: Equatable {
        /// It stays at the moment that it is at, while nobody looks.
        var isHeld = false
        /// It is always at the first moment.
        var isStill = false
        /// It only fades from one to the next, for whoever wants little to move.
        var isCalm = false
    }

    private static let round = "round"
    /// How long each change is left alone.
    private static let least = 0.6
    private let face = CALayer()
    private var shown: Frames?
    private var next: Frames?
    private var way = Way()
    private var freeAt: CFTimeInterval = 0
    private var isWaiting = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        FaceView.fit(face)
        layer?.addSublayer(face)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    /// A picture is nothing to click: whatever it lies on, such as a tab, gets the click.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.bounds = bounds
        face.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    private static func fit(_ layer: CALayer) {
        layer.contentsGravity = .resizeAspect
        layer.minificationFilter = .trilinear
    }

    /// Which of its round's pictures shows right now. Nil if it holds still.
    var moment: Int? {
        guard let all = (face.animation(forKey: FaceView.round) as? CAKeyframeAnimation)?.values, let now = face.presentation()?.contents as AnyObject? else { return nil }
        return all.firstIndex { ($0 as AnyObject) === now }
    }

    func show(_ frames: Frames, _ way: Way) {
        let isSameWay = way == self.way
        self.way = way
        guard frames != shown else {
            next = nil
            if !isSameWay { over { self.fade(0.25) } }
            return
        }
        next = frames
        goOver()
    }

    private func goOver() {
        guard let new = next, !isWaiting else { return }
        let now = CACurrentMediaTime()
        guard let before = shown, window != nil else {
            // Nobody saw another one here, so there's nothing to go over from.
            next = nil
            shown = new
            return over {}
        }
        guard now >= freeAt else {
            isWaiting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + freeAt - now) { [weak self] in
                self?.isWaiting = false
                self?.goOver()
            }
            return
        }
        next = nil
        shown = new
        freeAt = now + FaceView.least
        if way.isCalm {
            over { self.fade(0.3) }
        } else if before.look == new.look {
            over { self.fade(0.34); self.breathe() }
        } else {
            turn()
        }
    }

    /// Plays what is to be shown now, with what makes the change to it a soft one.
    private func over(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        play()
        change()
        CATransaction.commit()
    }

    private func play() {
        guard let frames = shown else { return }
        face.removeAnimation(forKey: FaceView.round)
        let moment = way.isStill ? 0 : Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: frames.seconds)
        face.contents = frames.images[min(frames.images.count - 1, Int(moment / frames.seconds * Double(frames.images.count)))]
        guard frames.moves, !way.isHeld, !way.isStill else { return }
        let round = CAKeyframeAnimation(keyPath: "contents")
        round.values = frames.images
        round.calculationMode = .discrete
        round.duration = frames.seconds
        round.repeatCount = .infinity
        round.isRemovedOnCompletion = false
        round.beginTime = face.convertTime(CACurrentMediaTime(), from: nil) - moment
        face.add(round, forKey: FaceView.round)
    }

    // MARK: From one to the next

    /// The one before goes over into this one. What both have in common stays as it is.
    private func fade(_ seconds: Double) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.fillMode = .backwards
        face.add(fade, forKey: kCATransition)
    }

    /// It draws itself together a little, as for a breath, while its mood changes.
    private func breathe() {
        let breath = CAKeyframeAnimation(keyPath: "transform.scale")
        breath.values = [1, 0.93, 1.02, 1]
        breath.keyTimes = [0, 0.36, 0.74, 1]
        breath.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
        breath.duration = 0.52
        face.add(breath, forKey: "breath")
    }

    /// Another look takes the place of the one before: that shrinks away, and the new one springs up out of a soft light.
    private func turn() {
        let old = CALayer()
        FaceView.fit(old)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        old.bounds = face.bounds
        old.position = face.position
        old.contents = face.presentation()?.contents ?? face.contents
        old.opacity = 0
        layer?.insertSublayer(old, below: face)
        play()
        CATransaction.commit()

        let now = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
        old.add(FaceView.moves("opacity", from: 1, to: 0, 0.24, .easeIn), forKey: "goes")
        old.add(FaceView.moves("transform.scale", from: 1, to: 0.5, 0.26, .easeIn), forKey: "shrinks")
        CATransaction.commit()

        let comes = FaceView.moves("opacity", from: 0, to: 1, 0.18, .easeOut)
        let springs = CASpringAnimation(perceptualDuration: 0.5, bounce: 0.34)
        springs.keyPath = "transform.scale"
        springs.fromValue = 0.4
        springs.toValue = 1
        springs.duration = springs.settlingDuration
        springs.fillMode = .backwards
        for change in [comes, springs] { change.beginTime = face.convertTime(now, from: nil) + 0.14 }
        face.add(comes, forKey: "comes")
        face.add(springs, forKey: "springs")
        if bounds.width >= 24 { shine() }
    }

    private static func moves(_ path: String, from: Double, to: Double, _ seconds: Double, _ pace: CAMediaTimingFunctionName) -> CABasicAnimation {
        let move = CABasicAnimation(keyPath: path)
        move.fromValue = from
        move.toValue = to
        move.duration = seconds
        move.timingFunction = CAMediaTimingFunction(name: pace)
        move.fillMode = .backwards
        return move
    }

    /// A light that opens behind the new one and is gone again.
    private func shine() {
        let light = CAGradientLayer()
        light.type = .radial
        light.colors = [Brand.violet.opacity(0.75), Brand.glacier.opacity(0.35), Brand.green.opacity(0.12), Brand.green.opacity(0)].map { NSColor($0).cgColor }
        light.locations = [0, 0.4, 0.7, 1]
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        light.bounds = CGRect(x: 0, y: 0, width: bounds.width * 2, height: bounds.width * 2)
        light.position = face.position
        light.opacity = 0
        layer?.insertSublayer(light, at: 0)
        CATransaction.begin()
        CATransaction.setCompletionBlock { light.removeFromSuperlayer() }
        let glows = CAKeyframeAnimation(keyPath: "opacity")
        glows.values = [0, 1, 0]
        glows.keyTimes = [0, 0.32, 1]
        glows.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        glows.duration = 0.9
        light.add(glows, forKey: "glows")
        light.add(FaceView.moves("transform.scale", from: 0.3, to: 1, 0.9, .easeOut), forKey: "opens")
        CATransaction.commit()
    }
}

/// The Personal Agent, small, at the corner of another agent's mark: it may give that one work.
struct LeadsBadge: View {
    let emoji: String
    var size: CGFloat = 28
    @Environment(\.theme) private var theme

    var body: some View {
        Orb(emoji: emoji, size: size * 0.78, isLive: false)
            .frame(width: size, height: size)
            .background(Circle().fill(theme.raised).shadow(color: theme.shadow, radius: size * 0.14, y: size * 0.04))
            .accessibilityHidden(true)
    }
}
