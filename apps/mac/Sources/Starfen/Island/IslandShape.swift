import AppKit
import QuartzCore
import StarfenKit
import SwiftUI

/// The notch that the Island grows out of. A screen without one gets a small one in the middle.
struct Notch: Equatable, Sendable {
    var width: CGFloat = 188
    var height: CGFloat = 33
    /// Whether the screen has a real one. If not, nothing is drawn while the Island rests.
    var isReal = true

    /// How high the Island is beside it. It hangs a little lower than a real one, so its light runs on below that, unbroken.
    var bar: CGFloat { isReal ? height + 5 : height }

    /// The notch that the design is drawn with.
    static let design = Notch()
}

/// How big the Island is in a scene, and which light it has.
struct IslandForm: Equatable, Sendable {
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat
    var light: Light?
    /// How wide the drop that buds off to the side is. Zero if there is none.
    var bud: CGFloat = 0

    /// The form for a scene. `below` is how tall its content is under the notch.
    static func of(_ scene: IslandScene, notch: Notch, below: CGFloat) -> IslandForm {
        // Widths are told as the design tells them, for a notch of 188, and follow the real notch.
        func wide(_ design: CGFloat) -> CGFloat { design - 188 + notch.width }
        let open = notch.bar + below
        switch scene {
        case .rest: return IslandForm(width: notch.width, height: notch.height, radius: 13, light: nil)
        case .work: return IslandForm(width: wide(520), height: notch.bar, radius: 16, light: .green)
        case .split: return IslandForm(width: wide(520), height: notch.bar, radius: 16, light: .green, bud: 96)
        case .wake: return IslandForm(width: wide(560), height: notch.bar, radius: 16, light: .violet)
        case .remote: return IslandForm(width: wide(600), height: notch.bar, radius: 16, light: .glacier)
        case .peek: return IslandForm(width: wide(520), height: open, radius: 30, light: .green)
        case .approve: return IslandForm(width: wide(520), height: open, radius: 30, light: .ember)
        case .ask: return IslandForm(width: wide(520), height: open, radius: 28, light: .green)
        case .there: return IslandForm(width: wide(520), height: open, radius: 28, light: .ember)
        case .word: return IslandForm(width: wide(520), height: open, radius: 30, light: .violet)
        case .asked: return IslandForm(width: wide(520), height: open, radius: 30, light: .ember)
        case .handover: return IslandForm(width: wide(540), height: open, radius: 30, light: .ember)
        case .drop: return IslandForm(width: wide(560), height: open, radius: 30, light: .glacier)
        case .listen: return IslandForm(width: wide(520), height: open, radius: 28, light: .violet)
        case .done(let work): return IslandForm(width: wide(520), height: open, radius: 30, light: work.wentWrong ? .flare : .green)
        case .several(let works): return IslandForm(width: wide(520), height: open, radius: 30, light: works.allSatisfy(\.wentWrong) ? .flare : .green)
        case .pair: return IslandForm(width: wide(520), height: open, radius: 28, light: .glacier)
        }
    }

    /// Where the drop sits, counted from the middle: beside the Island, or hidden inside it.
    var budGap: CGFloat { bud > 0 ? 13 : -30 }
}

/// A rectangle whose lower corners are round: what hangs from the top of the screen.
struct Hanging: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0), style: .continuous)
    }
}

/// The black body of the Island: the notch, the capsule and the drop, melted into one shape.
struct IslandBody: View {
    let form: IslandForm
    let notch: Notch
    /// How far the shapes reach above the screen's edge, so that the top stays sharp.
    static let above: CGFloat = 40
    /// The light along the lower edge takes this much of its height away, so what stands in it is centered above that.
    static let hem: CGFloat = 1

    var body: some View {
        // It is painted beside the main thread, which would wait for each of its pictures: the window goes on while the Island opens.
        Canvas(rendersAsynchronously: true) { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            // Blur, then keep what is more than half there: near shapes flow into each other.
            var melted = context
            melted.addFilter(.alphaThreshold(min: 0.42, color: .black))
            melted.addFilter(.blur(radius: 5))
            melted.drawLayer { layer in
                for id in 0..<3 {
                    if let symbol = layer.resolveSymbol(id: id) { layer.draw(symbol, at: middle) }
                }
            }
            // The light on it is in the same picture: as one of its own it would be painted anew all the while the Island grows.
            if let light = context.resolveSymbol(id: 3) { context.draw(light, at: middle) }
        } symbols: {
            piece(width: notch.isReal || form.light != nil ? notch.width : 0, height: notch.height, radius: 13, offset: 0)
                .tag(0)
            piece(width: form.width, height: form.height, radius: form.radius, offset: 0)
                .animation(Motion.spring, value: form)
                .tag(1)
            piece(width: form.bud, height: notch.bar, radius: 16, offset: form.width / 2 + form.budGap + form.bud / 2)
                .animation(Motion.bounce, value: form)
                .tag(2)
            light
                .animation(Motion.spring, value: form)
                .tag(3)
        }
        .allowsHitTesting(false)
    }

    /// The light along the lower edge, from inside.
    private var light: some View {
        let color = form.light?.color ?? .clear, shape = Hanging(radius: form.radius)
        return shape
            .stroke(LinearGradient(colors: [.clear, color.opacity(0.55)], startPoint: UnitPoint(x: 0.5, y: 0.4), endPoint: .bottom), lineWidth: 1)
            .background {
                LinearGradient(colors: [.clear, color.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(14, form.height / 2))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .clipShape(shape)
            }
            .frame(width: form.width, height: form.height)
            .padding(.top, Self.above)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// One black piece, hung from the top and moved sideways from the middle.
    private func piece(width: CGFloat, height: CGFloat, radius: CGFloat, offset: CGFloat) -> some View {
        Color.clear
            .overlay(alignment: .top) {
                Hanging(radius: radius)
                    .fill(.black)
                    .frame(width: max(0, width), height: height + Self.above)
                    .offset(x: offset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The light that shines out from behind the Island. As a filter in SwiftUI it would be worked out anew for every picture of
/// whatever plays or scrolls beneath, in any app. A layer's shadow is kept as a picture.
struct IslandGlow: NSViewRepresentable {
    let form: IslandForm
    let notch: Notch
    @Environment(\.isPicture) private var isPicture

    func makeNSView(context: Context) -> IslandGlowView { IslandGlowView() }
    func updateNSView(_ view: IslandGlowView, context: Context) { view.show(form, notch, softly: !isPicture) }
}

/// Its layers go from one form to another by themselves, at the pace of the black shape before them.
final class IslandGlowView: LayersView {
    /// Behind the Island itself, and behind the drop beside it.
    private let main = CALayer(), bud = CALayer()
    private var shown: (form: IslandForm, notch: Notch)?

    override func build() {
        // It is soft, so a picture of it with half the points looks the same.
        layer?.shouldRasterize = true
        layer?.rasterizationScale = 1
        for light in [main, bud] {
            (light.shadowRadius, light.shadowOffset, light.shadowOpacity) = (14, .zero, 0)
            layer?.addSublayer(light)
        }
        bud.shadowColor = Light.pink.layerColor()
    }

    override func place() {
        for light in [main, bud] { light.frame = bounds }
        if let shown { lay(shown.form, shown.notch, from: nil) }
    }

    func show(_ form: IslandForm, _ notch: Notch, softly: Bool) {
        let before = shown
        shown = (form, notch)
        guard before?.form != form || before?.notch != notch else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lay(form, notch, from: softly ? before?.form : nil)
        CATransaction.commit()
    }

    private func lay(_ form: IslandForm, _ notch: Notch, from before: IslandForm?) {
        let isSoft = before != nil
        // Without a light it keeps the color that it goes out in.
        if let light = form.light {
            // One that comes out of the dark has its color from the start.
            turn(main, "shadowColor", to: light.layerColor(), softly: before?.light != nil, 0.32)
        }
        turn(main, "shadowOpacity", to: Float(form.light == nil ? 0 : 0.62), softly: isSoft, 0.32)
        turn(main, "shadowPath", to: hanging(form.width, form.height, form.radius), softly: isSoft, 0.32)
        turn(bud, "shadowOpacity", to: Float(form.bud > 0 ? 0.62 : 0), softly: isSoft, 0.45)
        turn(bud, "shadowPath", to: hanging(form.bud, notch.bar, 16, aside: form.width / 2 + form.budGap + form.bud / 2), softly: isSoft, 0.45)
    }

    /// Sets something, and lets it spring there from how it is on the screen now.
    private func turn(_ light: CALayer, _ key: String, to new: Any, softly: Bool, _ bounce: Double) {
        let now = (light.presentation() ?? light).value(forKey: key)
        light.setValue(new, forKey: key)
        light.removeAnimation(forKey: key)
        guard softly, let now else { return }
        let spring = CASpringAnimation(perceptualDuration: bounce > 0.4 ? 0.55 : 0.5, bounce: bounce)
        spring.keyPath = key
        spring.fromValue = now
        spring.duration = spring.settlingDuration
        spring.goes(at: .runs)
        spring.fillMode = .backwards
        light.add(spring, forKey: key)
    }

    /// A little smaller than what it is behind, and lower. It always has the same corners, so that one can turn into another.
    private func hanging(_ width: CGFloat, _ height: CGFloat, _ radius: CGFloat, aside: CGFloat = 0) -> CGPath {
        let room = CGRect(x: bounds.midX + aside - width * 0.48, y: 5, width: width * 0.96, height: height * 0.9)
        let round = min(radius, room.width / 2, room.height / 2), path = CGMutablePath()
        path.move(to: CGPoint(x: room.minX, y: room.minY))
        path.addLine(to: CGPoint(x: room.maxX, y: room.minY))
        path.addLine(to: CGPoint(x: room.maxX, y: room.maxY - round))
        path.addQuadCurve(to: CGPoint(x: room.maxX - round, y: room.maxY), control: CGPoint(x: room.maxX, y: room.maxY))
        path.addLine(to: CGPoint(x: room.minX + round, y: room.maxY))
        path.addQuadCurve(to: CGPoint(x: room.minX, y: room.maxY - round), control: CGPoint(x: room.minX, y: room.maxY))
        path.closeSubpath()
        return path
    }
}
