import SwiftUI

/// What the app wears: a sky, and the glass and the aurora as the user set them.
struct Dress: Equatable, Sendable {
    let sky: Sky
    /// How clear the glass is: 0 is solid, 1 is as clear as it gets.
    var clear = Glass.usual
    /// How strong the aurora is: 0 is none, 1 is all of it.
    var aurora = 0.85

    var theme: Theme { Theme(sky: sky) }
    var glass: Glass { Glass(sky: sky, clear: clear) }
    var auroraOpacity: Double { min(1, (sky == .night ? 1.12 : 0.59) * aurora) }
}

/// What glass is filled with. The clearer the user wants it, the more of the sky comes through.
struct Glass: Equatable, Sendable {
    let sky: Sky
    var clear = Glass.usual

    static let usual = 0.6

    /// Whether it is a solid sheet: the user set it so, or the Mac reduces transparency.
    var isSolid: Bool { clear <= 0.001 }

    func fill(_ kind: GlassKind) -> Color {
        switch (kind, sky) {
        case (.pane, .night): Color(hex: 0x0D0F1C).opacity(0.92 - 0.64 * clear)
        case (.control, .night): Color(hex: 0x22263E).opacity(0.88 - 0.58 * clear)
        case (.sheet, .night): Color(hex: 0x16192C).opacity(0.94 - 0.58 * clear)
        case (.solid, .night): Color(hex: 0x141728).opacity(0.97 - 0.30 * clear)
        case (.pane, .day): Color.white.opacity(0.94 - 0.62 * clear)
        case (.control, .day): Color.white.opacity(0.96 - 0.50 * clear)
        case (.sheet, .day): Color.white.opacity(0.97 - 0.46 * clear)
        case (.solid, .day): Color.white.opacity(0.98 - 0.22 * clear)
        }
    }

    /// What the user said, in the talk: the one sheet that has a color of its own.
    var mine: Color {
        sky == .night ? Color(hex: 0x6C5CF0).opacity(1 - 0.36 * clear) : Color(hex: 0x5D3FD8).opacity(1 - 0.22 * clear)
    }
}

// While a hand moves a slider, only the glass or the aurora is drawn again, and not every text. So the pages aren't told by
// their environment: when that changes, the system goes through every view of its own in it. They ask the page they are in.

/// The glass here: as the page around wears it, or else as the views around were told to.
@propertyWrapper struct GlassHere: DynamicProperty {
    @Environment(\.pagePlace) private var place
    @Environment(\.dress) private var told

    var wrappedValue: Glass { place.glass ?? told.glass }
}

/// How strong the aurora is here.
@propertyWrapper struct AuroraHere: DynamicProperty {
    @Environment(\.pagePlace) private var place
    @Environment(\.dress) private var told

    var wrappedValue: Double { (place.worn ?? told).auroraOpacity }
}

private struct DressKey: EnvironmentKey {
    static let defaultValue = Dress(sky: .night)
}

extension EnvironmentValues {
    fileprivate var dress: Dress {
        get { self[DressKey.self] }
        set { self[DressKey.self] = newValue }
    }
}

extension View {
    /// Tells views that are in no page what to wear.
    func wears(_ dress: Dress) -> some View {
        environment(\.dress, dress).environment(\.theme, dress.theme)
    }
}
