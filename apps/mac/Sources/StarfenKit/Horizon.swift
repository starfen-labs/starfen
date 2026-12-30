import Foundation

/// The line that day comes up behind and goes down behind: part of a circle so large that its middle lies far below the window.
public struct Horizon: Sendable {
    /// Over how much of it the one look goes into the other.
    public static let edge = 300.0

    /// The middle of the circle, in a window whose lower left corner is at nought.
    public let center: CGPoint
    /// How large the circle is while nothing of it is in the window yet, and once it is all over the window.
    public let down, up: Double

    public init(size: CGSize) {
        let below = size.width * 0.62
        center = CGPoint(x: size.width / 2, y: -below)
        down = below - 20
        up = hypot(size.width / 2, size.height + below) + Self.edge + 30
    }

    /// Where the edge begins and ends for a circle of this size, as parts of the largest one.
    public func stops(at radius: Double) -> [Double] { parts(of: [radius - Self.edge, radius]) }

    /// Where the light along the edge begins, is strongest and ends.
    public func glow(at radius: Double) -> [Double] { parts(of: [radius - Self.edge - 30, radius - 135, radius + 60]) }

    private func parts(of radii: [Double]) -> [Double] { radii.map { min(1, max(0, $0 / up)) } }
}
