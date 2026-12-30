import AppKit
import SwiftUI

/// A choice between a few things, in one capsule of glass. Under the chosen one lies a piece of glass in its own light.
struct Segments<Value: Hashable>: View {
    struct Option {
        let value: Value
        let title: String
        var icon: AnyView?
        /// Stands for the title, where there is no room for words. The pointer still tells those.
        var symbol: String?
        /// A number that goes with it, such as how many are at work.
        var badge: Int?
        var light: Light = .violet
        /// Whether its icon stands alone, where there are too many of them for words.
        var hasTitle = true
    }

    @Binding var selection: Value
    let options: [Option]
    var height: CGFloat = 36
    @Environment(\.theme) private var theme
    @State private var widths: [Value: CGFloat] = [:]
    @State private var over: Value?

    private static var gap: CGFloat { 2 }

    private func choose(_ value: Value) {
        guard value != selection else { return }
        withAnimation(Motion.spring) { selection = value }
    }

    /// Where the chosen one is, by how wide those before it are. Where it is in the window doesn't matter: while the window's
    /// bar moves, the piece under it has to stay in it.
    private var place: CGRect? {
        var from: CGFloat = 0
        for option in options {
            guard let width = widths[option.value] else { return nil }
            if option.value == selection { return CGRect(x: from, y: 0, width: width, height: height - 6) }
            from += width + Self.gap
        }
        return nil
    }

    var body: some View {
        HStack(spacing: Self.gap) {
            ForEach(options, id: \.value) { option in
                Button {
                    choose(option.value)
                } label: {
                    label(option, isOn: option.value == selection)
                }
                // It is chosen as the finger comes down, and not only once it is lifted.
                .buttonStyle(PressStyle(scale: 0.95) { choose(option.value) })
                .onHover { isOver in
                    if isOver { over = option.value } else if over == option.value { over = nil }
                }
                .help(option.symbol == nil && option.hasTitle ? "" : option.title)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(option.value == selection ? .isSelected : [])
            }
        }
        .background {
            if let place, let light = options.first(where: { $0.value == selection })?.light { Lit(place: place, light: light) }
        }
        .padding(3)
        .glass(.control, radius: height / 2, shadow: false)
    }

    private func label(_ option: Option, isOn: Bool) -> some View {
        let isLarge = height > 32
        let size: CGFloat = isLarge ? 13 : 12.5
        let badge = option.badge ?? 0, color = isOn ? theme.word(on: option.light) : over == option.value ? theme.text : theme.text2
        return HStack(spacing: 7) {
            if let icon = option.icon { icon.foregroundStyle(color) }
            if option.symbol != nil || option.hasTitle || badge > 0 {
                HStack(spacing: 7) {
                    if let symbol = option.symbol {
                        Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                    } else if option.hasTitle {
                        // It always has the room that it takes when it is chosen, so that nothing beside it moves then.
                        Text(option.title).font(.ui(size, .semibold)).hidden()
                            .overlay { Text(option.title).font(.ui(size, isOn ? .semibold : .medium)).fixedSize() }
                    }
                    if badge > 0 { Text("\(badge)").font(.round(isLarge ? 12 : 11.5, .semibold)).opacity(0.72) }
                }
                .foregroundStyle(color)
                .turns(isOn, alignment: .center)
            }
        }
        // Also for one that is chosen with the keys, or from elsewhere.
        .animation(.easeOut(duration: 0.2), value: isOn)
        .padding(.horizontal, option.symbol != nil ? 9 : isLarge ? 14 : 12)
        .frame(height: height - 6)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[option.value] = $0 }
        .contentShape(Capsule())
    }
}

/// The piece of glass under the one that is chosen, as wide as that.
struct Lit: NSViewRepresentable {
    let place: CGRect
    let light: Light
    /// Whom it lies under, if they move by themselves. Then it goes along with them, and only glides to another one.
    var under: AnyHashable?
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> LitView { LitView() }

    func updateNSView(_ view: LitView, context: Context) {
        let goesAlong = under != nil && under == view.under
        view.under = under
        view.go(to: place, light, theme.sky, softly: !goesAlong && !isPicture && !reduceMotion)
    }
}

/// Its layer takes it to the next one by itself, however busy the app is with what was chosen.
final class LitView: LayersView {
    private let piece = CALayer()
    private var at: CGRect?
    private var look: LitGlass?
    var under: AnyHashable?

    override func build() { layer?.addSublayer(piece) }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if var look, let scale = window?.backingScaleFactor, scale != look.scale {
            look.scale = scale
            wear(look, softly: false)
        }
    }

    func go(to place: CGRect, _ light: Light, _ sky: Sky, softly: Bool) {
        let isSameSky = look?.sky == sky
        wear(LitGlass(light: light, sky: sky, height: place.height, scale: window?.backingScaleFactor ?? 2), softly: softly && isSameSky)
        guard place != at else { return }
        let before = at
        at = place
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        piece.frame = place.insetBy(dx: -LitGlass.margin, dy: -LitGlass.margin)
        CATransaction.commit()
        guard softly, let before else { return }
        // The edge in front is quicker than the one behind, so that it is drawn long on its way.
        let isToTheRight = place.midX > before.midX
        for (way, side, isFirst) in [(before.minX - place.minX, -1.0, !isToTheRight), (before.maxX - place.maxX, 1.0, isToTheRight)] {
            let (lasting, bounce) = isFirst ? (0.3, 0.18) : (0.46, 0.09)
            piece.glide(from: way / 2, "position.x", lasting: lasting, bounce: bounce)
            piece.glide(from: way * side, "bounds.size.width", lasting: lasting, bounce: bounce)
        }
    }

    private func wear(_ new: LitGlass, softly: Bool) {
        guard new != look else { return }
        let before = piece.contents
        look = new
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        piece.contents = new.image
        piece.contentsScale = new.scale
        piece.contentsCenter = new.middle
        CATransaction.commit()
        guard softly, let before else { return }
        let turn = CABasicAnimation(keyPath: "contents")
        turn.fromValue = before
        turn.toValue = piece.contents
        turn.duration = 0.4
        turn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        turn.fillMode = .backwards
        piece.add(turn, forKey: "light")
    }
}

/// How such a piece looks, as a picture whose middle can be stretched: glass in a light, which it catches at both ends.
struct LitGlass: Hashable {
    var light: Light
    var sky: Sky
    var height: CGFloat
    var scale: CGFloat
    /// As wide as it is high, for what is as small as a day. Then nothing of it is stretched.
    var isRound = false

    /// The room around it, for what it throws on the glass under it.
    static let margin: CGFloat = 18
    /// How much of each end keeps its form.
    private var end: CGFloat { height / 2 + 6 }
    private var body: CGRect { CGRect(x: Self.margin, y: Self.margin, width: isRound ? height : 2 * end + 2, height: height) }

    /// The part of the picture that is stretched, of all of it.
    var middle: CGRect {
        let width = body.insetBy(dx: -Self.margin, dy: 0).width
        return CGRect(x: 0.5 - 0.5 / width, y: 0, width: 1 / width, height: 1)
    }

    private static var drawn: [LitGlass: CGImage] = [:]

    var image: CGImage? {
        if let image = Self.drawn[self] { return image }
        let image = draw()
        Self.drawn[self] = image
        return image
    }

    private func draw() -> CGImage? {
        let isNight = sky == .night, theme = Theme(sky: sky)
        let room = body.insetBy(dx: -Self.margin, dy: -Self.margin)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int((room.width * scale).rounded()), height: Int((room.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let shape = CGPath(roundedRect: body, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
        let around = CGMutablePath()
        around.addRect(room.insetBy(dx: -40, dy: -40))
        around.addPath(shape)
        /// Paints only the shadow of a shape. The shape itself stands far away, or its edge would show in the picture.
        func shadow(of path: CGPath, x: CGFloat = 0, y: CGFloat = 0, blur: CGFloat, _ color: CGColor?) {
            let away: CGFloat = 1000
            var aside = CGAffineTransform(translationX: away, y: 0)
            guard let path = path.copy(using: &aside) else { return }
            context.setShadow(offset: CGSize(width: (x - away) * scale, height: y * scale), blur: blur * scale, color: color)
            context.setFillColor(.black)
            context.addPath(path)
            context.fillPath(using: .evenOdd)
        }
        let near = theme.tint(light), far = theme.tint(light.beside)

        // What it throws lies around it alone: through the glass, one would see it.
        context.saveGState()
        context.addPath(around)
        context.clip(using: .evenOdd)
        shadow(of: shape, y: isNight ? -4 : -3, blur: isNight ? 14 : 11, near.copy(alpha: isNight ? 0.24 : 0.36))
        context.restoreGState()

        context.addPath(shape)
        context.clip()
        let glass = isNight
            ? [near.mixed(0.38, into: .white, 0.1), near.mixed(0.22, into: CGColor(srgbRed: 20 / 255, green: 24 / 255, blue: 44 / 255, alpha: 1), 0.3)]
            : [near.mixed(0.2, into: .white, 0.72), near.mixed(0.34, into: .white, 0.4)]
        if let falling = CGGradient(colorsSpace: space, colors: glass as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(falling, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
        }
        // The light that comes in at both ends: its own at one, and at the other the one beside it in the aurora.
        for (light, way) in [(near, -4.0), (far, 4.0)] { shadow(of: around, x: way, blur: isNight ? 7 : 6, light.copy(alpha: 0.42)) }
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setStrokeColor(CGColor(gray: 1, alpha: isNight ? 0.28 : 0.85))
        context.setLineWidth(1)
        context.addPath(CGPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), cornerWidth: height / 2 - 0.5, cornerHeight: height / 2 - 0.5, transform: nil))
        context.strokePath()
        return context.makeImage()
    }
}

/// A piece of that glass as wide as whatever lies on it, where it doesn't go from one place to another.
struct LitPiece: View {
    let height: CGFloat
    var light = Light.violet
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let image = LitGlass(light: light, sky: theme.sky, height: height, scale: scale).image {
            Image(decorative: image, scale: scale)
                .resizable(capInsets: EdgeInsets(top: 0, leading: LitGlass.margin + height / 2 + 6, bottom: 0, trailing: LitGlass.margin + height / 2 + 6))
                .padding(-LitGlass.margin)
                .frame(height: height)
                .allowsHitTesting(false)
        }
    }
}

/// A round piece of that glass, under a day that is chosen.
struct LitDisc: View {
    let size: CGFloat
    var light = Light.violet
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            if let image = LitGlass(light: light, sky: theme.sky, height: size, scale: scale, isRound: true).image {
                Image(decorative: image, scale: scale)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

extension CGColor {
    /// So much of this color, and for the rest another one that can be looked through.
    fileprivate func mixed(_ share: CGFloat, into other: CGColor, _ opacity: CGFloat) -> CGColor {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let mine = converted(to: space, intent: .defaultIntent, options: nil)?.components,
              let its = other.converted(to: space, intent: .defaultIntent, options: nil)?.components else { return self }
        let rest = (1 - share) * opacity, all = share + rest
        let parts = (0..<3).map { (mine[$0] * share + its[$0] * rest) / all }
        return CGColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: all)
    }
}
