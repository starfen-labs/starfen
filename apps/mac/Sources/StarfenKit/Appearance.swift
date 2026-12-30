import Foundation

/// How the app looks, as the user set it. It is kept between two launches.
public struct Appearance: Codable, Equatable, Sendable {
    /// Night, day, or whatever the Mac itself is set to.
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case system, night, day

        public var title: String {
            switch self {
            case .system: "Like the Mac"
            case .night: "Night"
            case .day: "Day"
            }
        }
    }

    public var mode: Mode
    /// How clear the glass is: 0 is solid, 1 is as clear as it gets.
    public var glass: Double
    /// How strong the aurora is: 0 is none, 1 is all of it.
    public var aurora: Double
    /// Whether the aurora moves.
    public var moves: Bool

    /// What the app looks like until the user changes something.
    public static let usual = Appearance()

    public init(mode: Mode = .system, glass: Double = 0.6, aurora: Double = 0.85, moves: Bool = true) {
        self.mode = mode
        self.glass = Self.unit(glass)
        self.aurora = Self.unit(aurora)
        self.moves = moves
    }

    /// Before, it was night until the user chose, and that was kept as `mode` either way. Only a `sky` was chosen for sure.
    private enum CodingKeys: String, CodingKey { case mode = "sky", glass, aurora, moves }

    /// A file from an older version, or one that someone changed by hand, is read as far as it makes sense.
    public init(from decoder: Decoder) throws {
        let kept = try decoder.container(keyedBy: CodingKeys.self)
        let usual = Appearance.usual
        mode = (try? kept.decode(String.self, forKey: .mode)).flatMap(Mode.init(rawValue:)) ?? usual.mode
        glass = Self.unit((try? kept.decode(Double.self, forKey: .glass)) ?? usual.glass)
        aurora = Self.unit((try? kept.decode(Double.self, forKey: .aurora)) ?? usual.aurora)
        moves = (try? kept.decode(Bool.self, forKey: .moves)) ?? usual.moves
    }

    private static func unit(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }

    /// Whether it is night in the app, given what the Mac itself is set to.
    public func isNight(macIsDark: Bool) -> Bool {
        switch mode {
        case .system: macIsDark
        case .night: true
        case .day: false
        }
    }

    /// How clear the glass is in the end. A Mac that is set to reduce transparency gets solid panes.
    public func clearness(reducesTransparency: Bool) -> Double {
        reducesTransparency ? 0 : glass
    }

    /// Whether the aurora moves in the end. A Mac that is set to reduce motion gets a still sky.
    public func isMoving(reducesMotion: Bool) -> Bool {
        moves && !reducesMotion && aurora > 0
    }
}
