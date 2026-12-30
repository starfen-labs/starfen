import CoreGraphics
import Foundation

/// When a window that fills the screen shows the row with its three lights, in places as the screen counts them: up from
/// the bottom.
public enum TopEdge {
    /// How high that row is.
    public static let row: CGFloat = 30
    /// The bar with the tabs under it, and for how long the pointer may rest there before the row goes.
    private static let bar: CGFloat = 54, rest: TimeInterval = 0.7

    /// It comes when the pointer is at the very top, and stays while that is there or on the row. On the bar under it the
    /// pointer may be on its way to a tab: nothing moves away from under it until it rests.
    public static func showsRow(_ isOut: Bool, pointer: CGPoint, rested: TimeInterval, menuBar: CGFloat, window: CGRect, screen: CGRect) -> Bool {
        guard pointer.x >= window.minX, pointer.x <= window.maxX, pointer.y <= screen.maxY else { return false }
        // Beside a notch the window begins under the menu bar's strip. Elsewhere its first row is the screen's.
        if pointer.y >= window.maxY - 1 { return true }
        let foot = window.maxY - covered(by: menuBar, window: window, screen: screen) - row
        return isOut && (pointer.y >= foot - 4 || (pointer.y >= foot - bar && rested < rest))
    }

    /// How much of the window the menu bar lies over once it comes: nothing where it has a strip of its own.
    public static func covered(by menuBar: CGFloat, window: CGRect, screen: CGRect) -> CGFloat {
        screen.maxY - window.maxY > 4 ? 0 : menuBar
    }
}
