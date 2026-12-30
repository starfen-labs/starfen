import SwiftUI

/// What a sheet of glass is for. All of it is the same material, and the user sets how clear it is.
enum GlassKind: Sendable {
    /// What floats over the sky for as long as the window is there: the sidebar, a panel.
    case pane
    /// A control that floats: the bar's capsules, the box to write in.
    case control
    /// Glass that text can always be read on, such as a menu.
    case solid
    /// A thin sheet that lies in the page and moves with it: a bubble, a card, a form.
    case sheet

    /// Whether it is the system's own Liquid Glass, which bends what is behind it. What lies in the page
    /// is a sheet of the same look without that: there are many of them, and they move.
    var floats: Bool { self != .sheet }
}

private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let kind: GlassKind
    let shape: S
    let shadow: Bool
    var fill: Color?
    var light: Light?
    @Environment(\.theme) private var theme
    @GlassHere private var glass

    func body(content: Content) -> some View {
        if kind.floats {
            let fill = fill ?? glass.fill(kind), sheen = theme.sheen
            content
                .background {
                    ZStack {
                        // The glass casts a shadow, and so does the color that lies in it, which dims the glass a little.
                        if !glass.isSolid {
                            if shadow { CastShadow(shape: shape, color: theme.shadow, strength: 1 + sheen.strength, isHollow: true) }
                            Color.clear.glassEffect(.clear, in: shape)
                        }
                        if shadow { CastShadow(shape: shape, color: theme.shadow, strength: fill.alpha) }
                        shape.fill(fill)
                        shape.fill(shadow ? sheen.shaded(by: theme.shadow) : sheen)
                    }
                }
                .overlay {
                    shape.strokeBorder(theme.rim, lineWidth: 1).allowsHitTesting(false)
                }
        } else {
            content.background { GlassSheet(shape: shape, look: .init(theme: theme, fill: fill ?? glass.fill(.sheet), hasShadow: shadow, light: light)) }
        }
    }
}

private extension Color {
    nonisolated var alpha: Double { NSColor(self).alphaComponent }
}

private extension Falling {
    /// How much it covers of what is behind it, on the whole.
    var strength: Double { stops.reduce(0) { $0 + $1.color.alpha } / Double(max(1, stops.count)) }

    /// The same light with the shadow under it that it casts itself.
    func shaded(by shadow: Color) -> Falling {
        guard let dark = NSColor(shadow).usingColorSpace(.sRGB) else { return self }
        return Falling(stops: stops.map { stop in
            guard let light = NSColor(stop.color).usingColorSpace(.sRGB) else { return stop }
            let over = light.alphaComponent, under = dark.alphaComponent * over * (1 - over), all = over + under
            guard all > 0 else { return stop }
            let mixed = { (part: (NSColor) -> CGFloat) in (part(light) * over + part(dark) * under) / all }
            return .init(color: Color(.sRGB, red: mixed(\.redComponent), green: mixed(\.greenComponent), blue: mixed(\.blueComponent), opacity: all), location: stop.location)
        })
    }
}

extension View {
    /// Liquid glass over the sky, with a bright rim.
    func glass(_ kind: GlassKind = .pane, radius: CGFloat = 20, shadow: Bool = true) -> some View {
        modifier(GlassSurface(kind: kind, shape: RoundedRectangle(cornerRadius: radius, style: .continuous), shadow: shadow))
    }

    /// Glass in a shape of its own, and in a color of its own if it has one. A sheet can have a light around it.
    func glass(_ kind: GlassKind, in shape: some InsettableShape, fill: Color? = nil, shadow: Bool = true, light: Light? = nil) -> some View {
        modifier(GlassSurface(kind: kind, shape: shape, shadow: shadow, fill: fill, light: light))
    }
}

/// A light behind a part, as if the aurora shone through there.
struct Glow: ViewModifier {
    let light: Light
    var radius: CGFloat = 12
    var strength: Double = 0.7
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.shadow(color: light.color.opacity(strength * theme.glow), radius: radius)
    }
}

extension View {
    func glow(_ light: Light, radius: CGFloat = 12, strength: Double = 0.7) -> some View {
        modifier(Glow(light: light, radius: radius, strength: strength))
    }
}
