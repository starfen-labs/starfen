import SwiftUI

/// The brand's fixed colors, as in the brand skill's `tokens.css`.
enum Brand {
    static let green = Color(hex: 0x1AFF9B)
    static let glacier = Color(hex: 0x49EAF2)
    static let violet = Color(hex: 0x9283FF)
    static let pink = Color(hex: 0xFF7FC0)
    static let ember = Color(hex: 0xFFBD4A)
    static let flare = Color(hex: 0xFF6266)
    static let mist = Color(hex: 0x8A91AD)
    static let void = Color(hex: 0x030409)
    static let night = Color(hex: 0x0A0C17)
    static let dusk = Color(hex: 0x181B2D)
    /// Text on a fill in one of the aurora's colors.
    static let onAurora = Color(hex: 0x05060A)
}

/// A light source: what a part glows in, and what that says about it.
enum Light: String, CaseIterable, Sendable {
    /// Go, progress, the first agent at work.
    case green
    /// Links, files, another device.
    case glacier
    /// The Personal Agent, thinking, selection.
    case violet
    /// A second agent.
    case pink
    /// Something waits for the user.
    case ember
    /// Danger.
    case flare
    /// None at all: what is off.
    case mist

    var color: Color {
        switch self {
        case .green: Brand.green
        case .glacier: Brand.glacier
        case .violet: Brand.violet
        case .pink: Brand.pink
        case .ember: Brand.ember
        case .flare: Brand.flare
        case .mist: Brand.mist
        }
    }

    /// The light beside it in the aurora.
    var beside: Light {
        switch self {
        case .green: .glacier
        case .glacier: .violet
        case .violet: .pink
        case .pink: .violet
        case .ember: .pink
        case .flare: .ember
        case .mist: .mist
        }
    }

    /// Red, green and blue between 0 and 1, for drawing light by hand.
    var parts: (Double, Double, Double) {
        switch self {
        case .green: (26 / 255, 1, 155 / 255)
        case .glacier: (73 / 255, 234 / 255, 242 / 255)
        case .violet: (146 / 255, 131 / 255, 1)
        case .pink: (1, 127 / 255, 192 / 255)
        case .ember: (1, 189 / 255, 74 / 255)
        case .flare: (1, 98 / 255, 102 / 255)
        case .mist: (138 / 255, 145 / 255, 173 / 255)
        }
    }
}

/// Night is the default sky. Day has the same colors on a bright one.
enum Sky: String, Sendable {
    case night, day

    var scheme: ColorScheme { self == .night ? .dark : .light }
    var appearance: NSAppearance.Name { self == .night ? .darkAqua : .aqua }
}

/// What turns with the sky.
struct Theme: Equatable, Sendable {
    let sky: Sky

    private var isNight: Bool { sky == .night }

    /// The color of text and lines, which takes any opacity.
    var ink: Color { isNight ? Color(hex: 0xF6F8FF) : Color(hex: 0x141726) }
    /// The color of the sky right behind the panes.
    var base: Color { isNight ? Color(hex: 0x090B16) : Color(hex: 0xEEF1FB) }
    var background: Color { isNight ? Brand.void : Color(hex: 0xEEF1FB) }
    var windowBackground: Color { isNight ? Color(hex: 0x080A14) : Color(hex: 0xE9EDFA) }
    var text: Color { ink }
    var text2: Color { ink.opacity(isNight ? 0.76 : 0.78) }
    var text3: Color { ink.opacity(isNight ? 0.58 : 0.64) }
    var control: Color { isNight ? ink.opacity(0.09) : Color.white.opacity(0.62) }
    var well: Color { isNight ? Brand.void.opacity(0.42) : ink.opacity(0.055) }
    var edge: Color { isNight ? Color.white.opacity(0.08) : ink.opacity(0.09) }
    /// How much the parts in the aurora glow.
    var glow: Double { isNight ? 1 : 0.55 }
    var shadow: Color { isNight ? Color.black.opacity(0.5) : Color(hex: 0x2C346E).opacity(0.22) }

    /// A light's color for text, which keeps 4.5:1 on the sky.
    func text(_ light: Light) -> Color {
        switch (light, sky) {
        case (.green, .night): Color(hex: 0x1AFF9B)
        case (.glacier, .night): Color(hex: 0x49EAF2)
        case (.violet, .night): Color(hex: 0xA99DFF)
        case (.pink, .night): Color(hex: 0xFF7FC0)
        case (.ember, .night): Color(hex: 0xFFBD4A)
        case (.flare, .night): Color(hex: 0xFF7B7E)
        case (.mist, .night): Color(hex: 0xB9BFD6)
        case (.green, .day): Color(hex: 0x007749)
        case (.glacier, .day): Color(hex: 0x007781)
        case (.violet, .day): Color(hex: 0x5D3FD8)
        case (.pink, .day): Color(hex: 0xC61D78)
        case (.ember, .day): Color(hex: 0x915B00)
        case (.flare, .day): Color(hex: 0xC21725)
        case (.mist, .day): Color(hex: 0x4A5068)
        }
    }

    // MARK: Glass

    /// The light that falls on a sheet from above.
    var sheen: Falling {
        isNight ? Falling(.white.opacity(0.075), .white.opacity(0.025)) : Falling(.white.opacity(0.5), .white.opacity(0.1))
    }

    /// The edge of a sheet, where it catches the light: bright on top, and all but gone below.
    var rim: Falling {
        isNight
            ? Falling(stops: [.init(color: .white.opacity(0.34), location: 0), .init(color: .white.opacity(0.11), location: 0.22), .init(color: .white.opacity(0.06), location: 1)])
            : Falling(stops: [.init(color: .white, location: 0), .init(color: .white.opacity(0.7), location: 0.3), .init(color: Color(hex: 0x2C346E).opacity(0.1), location: 1)])
    }

    /// What lies under a color on glass, so that it is as clear there as on the page.
    var lit: Color { isNight ? Color(hex: 0x0A0C17).opacity(0.3) : Color.white.opacity(0.55) }
    /// What is chosen among its neighbors: a lighter piece of the same glass.
    var chosen: Color { isNight ? Color.white.opacity(0.14) : Color.white.opacity(0.92) }
    /// What the pointer is over.
    var hovered: Color { isNight ? Color.white.opacity(0.07) : Color.white.opacity(0.5) }

    /// What is in the hand, over all else: nothing shows through it.
    var raised: Color { isNight ? Color(hex: 0x20243A) : .white }

    /// What a light gives to a piece of glass. By day it is a little deeper, so that it shows on white.
    func tint(_ light: Light) -> CGColor {
        switch (light, sky) {
        case (.green, .day): CGColor(srgbRed: 26 / 255, green: 229 / 255, blue: 142 / 255, alpha: 1)
        case (.glacier, .day): CGColor(srgbRed: 53 / 255, green: 217 / 255, blue: 232 / 255, alpha: 1)
        case (.mist, .day): CGColor(srgbRed: 169 / 255, green: 176 / 255, blue: 200 / 255, alpha: 1)
        default: light.layerColor()
        }
    }

    /// The color of words on such a piece.
    func word(on light: Light) -> Color {
        switch (light, sky) {
        case (_, .day): text(light)
        case (.green, .night): Color(hex: 0x5CFFBA)
        case (.glacier, .night): Color(hex: 0x7FF1F6)
        case (.violet, .night): Color(hex: 0xC3BAFF)
        case (.pink, .night): Color(hex: 0xFFB3DA)
        case (.ember, .night): Color(hex: 0xFFD58A)
        case (.flare, .night): Color(hex: 0xFFA9AB)
        case (.mist, .night): Color(hex: 0xD9DDEE)
        }
    }
}

// Written out by hand: the toolchain without Xcode has no `@Entry`.

/// Light that falls from top to bottom, for whoever paints it: SwiftUI, or a layer.
struct Falling: ShapeStyle, Sendable {
    var stops: [Gradient.Stop]

    init(stops: [Gradient.Stop]) { self.stops = stops }

    init(_ colors: Color...) {
        stops = colors.enumerated().map { .init(color: $1, location: CGFloat($0) / CGFloat(max(1, colors.count - 1))) }
    }

    func resolve(in environment: EnvironmentValues) -> LinearGradient {
        LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(sky: .night)
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// The brand's motion: things stretch, go a little too far, and settle.
enum Motion {
    static let spring = Animation.spring(response: 0.5, dampingFraction: 0.68)
    static let bounce = Animation.spring(response: 0.55, dampingFraction: 0.55)
    static let glide = Animation.spring(response: 0.6, dampingFraction: 0.95)
    static let quick = Animation.spring(response: 0.3, dampingFraction: 0.8)
    /// For what lights up under the pointer, and goes out behind it.
    static let hover = Animation.easeOut(duration: 0.15)
    /// For what comes into a talk: it settles without a bounce.
    static let arrive = Animation.spring(response: 0.4, dampingFraction: 0.9)
    /// For what opens and is folded away again: what is around it makes room, and stays where it comes to.
    static let fold = Animation.spring(folds)
    static let folds = Spring(response: 0.36, dampingRatio: 1)
}

extension View {
    /// Tells whether the pointer is over it. What that changes fades in and out.
    func hovers(_ isOver: Binding<Bool>) -> some View {
        onHover { over in withAnimation(Motion.hover) { isOver.wrappedValue = over } }
    }
}

extension AnyTransition {
    /// For what opens under the line that leads to it: it comes from there, and is gone before that closes over it.
    static var unfolds: AnyTransition {
        .asymmetric(insertion: .offset(y: -10).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    /// For what stands above a line that is written in: it comes up from there, and goes where it is, not over the words.
    static var standsAbove: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    /// For what opens between other things: they make room for it first, and only then it lights up there.
    static var lightsUp: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.26).delay(0.19)), removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    /// For what takes the place of something else: that is gone before this is there, so nobody sees two words in one place.
    static var swaps: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.08)), removal: .opacity.animation(.easeOut(duration: 0.09)))
    }

    /// For a row among others: it closes from below as fast as those under it come up, and opens the same way. It takes as
    /// long as they do, so what changes the rows has to say how they move.
    static var folds: AnyTransition { .modifier(active: Folded(share: 0), identity: Folded(share: 1)) }

    /// For a sheet that comes in at the side, and what is there makes room for it: it is gone before that takes its room again.
    static var beside: AnyTransition {
        .asymmetric(insertion: .offset(x: 28).combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.12)))
    }
}

/// Shows so much of a row from above, and that much of its light.
private struct Folded: ViewModifier {
    let share: CGFloat

    func body(content: Content) -> some View { content.opacity(share).clipShape(Curtain(share: share)) }

    private struct Curtain: Shape {
        var share: CGFloat
        var animatableData: CGFloat {
            get { share }
            set { share = newValue }
        }

        // Only from below, and only on its way: light that reaches out of the row isn't cut off.
        func path(in room: CGRect) -> Path {
            let far = 40.0
            return Path(CGRect(x: room.minX - far, y: room.minY - far, width: room.width + 2 * far, height: far + room.height * share + (share < 1 ? 0 : far)))
        }
    }
}

extension Font {
    /// Rounded numbers and short labels.
    static func round(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// Paths, code, and what a machine says.
    static func code(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}
