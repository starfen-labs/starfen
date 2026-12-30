import AppKit
import QuartzCore
import SwiftUI

/// A sheet of glass, made of layers. SwiftUI paints the light on it and its rim into a picture, and paints that
/// anew for every step that the sheet moves or grows. A talk is full of sheets: layers take such a step for free.
final class SheetView: LayersView {
    struct Look: Equatable {
        var theme: Theme
        var fill: Color
        var hasShadow: Bool
        /// The light around it, if it has one of its own: that of what waits for the user, for one.
        var light: Light?
    }

    private let sheet = CAShapeLayer()
    private let sheen = CAGradientLayer()
    private let sheenShape = CAShapeLayer()
    private let rim = CAGradientLayer()
    private let rimShape = CAShapeLayer()
    private let edge = CAShapeLayer()
    private let glow = CALayer()

    /// All that is drawn along its edge, and how far inside.
    private var outlines: [(CALayer, String, CGFloat)] {
        [(sheet, "path", 0), (sheet, "shadowPath", 0), (glow, "shadowPath", 0), (sheenShape, "path", 0), (rimShape, "path", 0.5), (edge, "path", 0.5)]
    }

    /// The edge of the sheet in its room, or of one that is that much smaller on every side.
    var outline: (CGRect, CGFloat) -> CGPath = { room, inset in CGPath(rect: room.insetBy(dx: inset, dy: inset), transform: nil) }

    var look: Look? {
        didSet { if let look, look != oldValue { paint(look) } }
    }

    override func build() {
        sheen.mask = sheenShape
        rim.mask = rimShape
        for line in [rimShape, edge] { (line.fillColor, line.lineWidth) = (nil, 1) }
        rimShape.strokeColor = .white
        glow.shadowRadius = 14
        glow.shadowOffset = .zero
        for part in [glow, sheet, sheen, rim, edge] { layer?.addSublayer(part) }
    }

    private func paint(_ look: Look) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fill = NSColor(look.fill).cgColor
        sheet.fillColor = fill
        sheen.show(look.theme.sheen)
        rim.show(look.theme.rim)
        // Clear glass casts a weaker shadow, which a shadow with a path of its own doesn't know.
        let shadow = NSColor(look.theme.shadow).cgColor
        let light = look.theme.sheen.stops.map { NSColor($0.color).alphaComponent }.reduce(0, +) / CGFloat(max(1, look.theme.sheen.stops.count))
        sheet.shadowColor = shadow.copy(alpha: 1)
        let covers = 1 - (1 - fill.alpha) * (1 - light)
        sheet.shadowOpacity = look.hasShadow ? Float(shadow.alpha * 0.55 * covers) : 0
        sheet.shadowRadius = 9
        sheet.shadowOffset = CGSize(width: 0, height: 4)
        let own = look.light.map { NSColor($0.color).cgColor }
        edge.strokeColor = own?.copy(alpha: 0.45)
        (glow.shadowColor, glow.shadowOpacity) = (own, own == nil ? 0 : Float(0.16 * look.theme.glow * covers))
        CATransaction.commit()
    }

    override func place() {
        let edge = outline(bounds, 0)
        // It stays as it is while the sky moves behind it, so the system may keep it as one picture. A very tall one is too much to keep.
        layer?.shouldRasterize = bounds.height < 700
        let was = sheet.frame, isShifted = Shift.isOn && sheet.path != nil && was.size != bounds.size
        for part in [sheet, sheen, sheenShape, rim, rimShape, glow, self.edge] {
            part.frame = bounds
            if isShifted { Shift.grow(part, from: was) }
        }
        guard sheet.path != edge else { return }
        for (part, key, inset) in outlines {
            let path = outline(bounds, inset)
            if isShifted {
                let turns = CASpringAnimation(perceptualDuration: Motion.folds.response, bounce: 0)
                (turns.keyPath, turns.fromValue, turns.duration) = (key, (part.presentation() ?? part).value(forKey: key), turns.settlingDuration)
                turns.fillMode = .backwards
                part.add(turns, forKey: key)
            }
            part.setValue(path, forKey: key)
        }
    }

    /// Comes out of a smaller sheet in its room, or folds into that. Its own light goes on once it is open, and off before it folds.
    func turn(_ small: CGRect, opens: Bool) {
        layer?.shouldRasterize = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.layer?.shouldRasterize = self.map { $0.bounds.height < 700 } ?? false }
        let little = CGRect(origin: .zero, size: small.size)
        for part in [sheet, sheen, rim, edge, glow] { part.turn(small, opens: opens) }
        // These two lie in the light that they cut out.
        for part in [sheenShape, rimShape] { part.turn(little, opens: opens) }
        for (part, key, inset) in outlines { part.turn(key, outline(little, inset), outline(bounds, inset), opens: opens) }
        for part in [edge, glow] { opens ? part.fade(from: 0, after: 0.2, for: 0.35) : part.fade(from: 1, after: 0, for: 0.1) }
        CATransaction.commit()
    }

    /// Is whole again after it folded, for a card that is wanted once more.
    func unfolds() {
        layer?.unfolds()
        for part in [sheet, sheen, sheenShape, rim, rimShape, edge, glow] { part.unfolds() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for part in [sheet, sheen, sheenShape, rim, rimShape, edge, glow] { part.contentsScale = scale }
        layer?.rasterizationScale = scale
    }
}

extension CAGradientLayer {
    /// Shows light that falls from top to bottom.
    func show(_ light: Falling) {
        colors = light.stops.map { NSColor($0.color).cgColor }
        locations = light.stops.map { NSNumber(value: $0.location) }
    }
}

/// Puts a sheet of glass behind something.
struct GlassSheet<S: InsettableShape>: NSViewRepresentable {
    let shape: S
    let look: SheetView.Look

    func makeNSView(context: Context) -> SheetView { SheetView() }

    func updateNSView(_ view: SheetView, context: Context) {
        view.outline = { room, inset in shape.inset(by: inset).path(in: room).cgPath }
        view.look = look
        view.needsLayout = true
    }
}

/// The shadow of something whose shape is known. It is told that shape, and kept as a picture: a shadow that has to find it
/// out by itself has all that casts it drawn once more on the side, for each picture that the sky behind it moves.
final class ShadowView: LayersView {
    private let room = CALayer()
    private let cast = CALayer()
    private let hole = CAShapeLayer()
    var outline: (CGRect, CGFloat) -> CGPath = { room, inset in CGPath(rect: room.insetBy(dx: inset, dy: inset), transform: nil) }
    /// Whether it is only around what casts it. Glass bends what is behind it, and would show it inside too.
    var isHollow = false

    private static let reach: CGFloat = 72

    override func build() {
        cast.shadowRadius = 18
        cast.shadowOffset = CGSize(width: 0, height: 10)
        hole.fillRule = .evenOdd
        room.shouldRasterize = true
        room.addSublayer(cast)
        layer?.addSublayer(room)
    }

    func show(_ color: Color, strength: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let color = NSColor(color).cgColor
        cast.shadowColor = color.copy(alpha: 1)
        cast.shadowOpacity = Float(min(1, color.alpha * strength))
        CATransaction.commit()
    }

    override func place() {
        let edge = outline(bounds, 0)
        guard cast.shadowPath != edge || (room.mask == nil) == isHollow else { return }
        for part in [room, cast, hole] { part.frame = bounds }
        cast.shadowPath = edge
        // The rim lies over the last bit, so that no light comes through between the two.
        let around = CGMutablePath()
        around.addRect(bounds.insetBy(dx: -Self.reach, dy: -Self.reach))
        around.addPath(outline(bounds, 0.5))
        hole.path = around
        room.mask = isHollow ? hole : nil
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for part in [room, cast, hole] { part.contentsScale = scale }
        room.rasterizationScale = scale
    }
}

struct CastShadow<S: InsettableShape>: NSViewRepresentable {
    let shape: S
    let color: Color
    let strength: Double
    var isHollow = false

    func makeNSView(context: Context) -> ShadowView { ShadowView() }

    func updateNSView(_ view: ShadowView, context: Context) {
        view.outline = { room, inset in shape.inset(by: inset).path(in: room).cgPath }
        view.isHollow = isHollow
        view.show(color, strength: strength)
        view.needsLayout = true
    }
}
