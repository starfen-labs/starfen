import Dispatch
import Foundation

/// The sky behind the wall of devices: five curtains of light over the day's or the night's own color. It holds still,
/// so it is worked out once, as a picture that every window shows its part of.
public enum WallSky {
    private typealias Color = SIMD3<Double>

    /// The color at a place. `x` and `y` are in heights of the sky, from its top left.
    public static func color(x: Double, y: Double, isNight: Bool) -> (red: Double, green: Double, blue: Double) {
        let color = light(x, y, isNight)
        return (color.x, color.y, color.z)
    }

    /// The whole of it as a picture: red, green, blue and one more byte for each point, row by row.
    public static func picture(wide: Int, high: Int, isNight: Bool) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: wide * high * 4)
        bytes.withUnsafeMutableBufferPointer { all in
            // Each row is written by one thread only, so the rows can be shared out.
            DispatchQueue.concurrentPerform(iterations: high) { row in
                let y = (Double(row) + 0.5) / Double(high)
                for column in 0..<wide {
                    let color = light((Double(column) + 0.5) / Double(high), y, isNight), at = (row * wide + column) * 4
                    all[at] = UInt8(max(0, min(255, color.x * 255)))
                    all[at + 1] = UInt8(max(0, min(255, color.y * 255)))
                    all[at + 2] = UInt8(max(0, min(255, color.z * 255)))
                }
            }
        }
        return bytes
    }

    // MARK: The light

    /// The moment that the sky holds still at.
    private static let moment = 0.08

    private static func part(_ value: Double) -> Double { value - value.rounded(.down) }
    private static func mix(_ from: Double, _ to: Double, _ share: Double) -> Double { from + (to - from) * share }
    private static func mix(_ from: Color, _ to: Color, _ share: Double) -> Color { from + (to - from) * share }

    private static func smooth(_ from: Double, _ to: Double, _ value: Double) -> Double {
        let share = max(0, min(1, (value - from) / (to - from)))
        return share * share * (3 - 2 * share)
    }

    /// A number that looks like chance, and is the same every time for the same place.
    private static func chance(_ x: Double, _ y: Double) -> Double {
        var q = Color(part(x * 0.1031), part(y * 0.1031), part(x * 0.1031))
        let sum = q.x * (q.y + 33.33) + q.y * (q.z + 33.33) + q.z * (q.x + 33.33)
        q += sum
        return part((q.x + q.y) * q.z)
    }

    /// Chance that goes softly from one whole number to the next.
    private static func wave(_ value: Double) -> Double {
        let whole = value.rounded(.down), share = value - whole
        return mix(chance(whole, 7.3), chance(whole + 1, 7.3), share * share * (3 - 2 * share))
    }

    /// One curtain: how strong it is here, and how high this is above its hem.
    private static func curtain(_ x: Double, _ y: Double, _ hangs: Double, _ sways: Double, _ wide: Double, _ turn: Double, lean: Double, tall: Double) -> (Double, Double) {
        let time = moment
        let sway = sin(x * wide + turn + time * 1.3) * 0.6 + sin(x * wide * 2.3 - turn * 1.7 - time) * 0.26 + sin(x * wide * 0.47 + turn * 0.6 + time * 0.6) * 0.5
        let hem = hangs + lean * (x - 0.9) + sways * sway, up = hem - y
        let low = smooth(-0.008, 0.004, up), fall = exp(-max(up, 0) / tall)
        // Its rays are fine at the hem, and wide where it fades.
        let across = x * 30 + sin(y * 3 + turn) * 1.1 + hem * 20, near = exp(-max(up, 0) / (tall * 0.45))
        let ray = wave(across + time * 1.7) * 0.55 + wave(across * 2.7 - time * 2.6) * 0.30 + wave(across * 6.1 + time * 3.3) * 0.15 * near
        let rays = (mix(0.74, 0.46, near) + mix(0.44, 0.92, near) * ray) * (0.84 + 0.32 * wave(x * 2.4 + time * 2 + turn))
        return (low * fall * rays, max(up, 0) / tall)
    }

    private static func light(_ x: Double, _ y: Double, _ isNight: Bool) -> Color {
        func tall(_ day: Double) -> Double { isNight ? 0.27 : day }
        let a = curtain(x, y, 0.585, 0.075, 2.1, 0.4, lean: -0.07, tall: tall(0.15)), b = curtain(x, y, 0.40, 0.06, 1.5, 2.3, lean: 0.075, tall: tall(0.14))
        let c = curtain(x, y, 0.88, 0.06, 2.8, 4.1, lean: -0.03, tall: tall(0.12)), e = curtain(x, y, 0.235, 0.05, 2.4, 5.2, lean: -0.05, tall: tall(0.16))
        let g = curtain(x, y, 0.735, 0.05, 1.9, 1.3, lean: 0.06, tall: tall(0.12))
        var color: Color
        if isNight {
            // By night the curtains are light in the dark, and add up.
            color = mix(Color(0.016, 0.022, 0.052), Color(0.030, 0.050, 0.105), y)
            color += mix(Color(0.16, 0.42, 1), Color(0.42, 0.24, 0.90), smooth(0, 1.1, e.1)) * (e.0 * 0.30)
            color += mix(Color(0.14, 0.78, 0.95), Color(0.70, 0.34, 0.98), smooth(0, 1.1, b.1)) * (b.0 * 0.46)
            color += mix(Color(0.10, 0.95, 0.55), Color(0.52, 0.30, 1), smooth(0, 1.1, a.1)) * (a.0 * 0.62)
            color += mix(Color(0.50, 0.36, 1), Color(0.95, 0.34, 0.72), smooth(0, 1.1, g.1)) * (g.0 * 0.30)
            color += mix(Color(0.30, 0.98, 0.50), Color(0.98, 0.36, 0.74), smooth(0, 1.1, c.1)) * (c.0 * 0.52)
        } else {
            // By day they lie over each other, the lowest in front, and each is brightest where it begins.
            color = mix(Color(0.60, 0.74, 1), Color(1, 0.84, 0.90), smooth(0.05, 1, y))
            color = mix(color, mix(Color(0.40, 0.60, 1), Color(0.56, 0.52, 0.98), smooth(0, 1, e.1)), min(1, e.0 * 0.92))
            color = mix(color, mix(Color(0.34, 0.80, 1), Color(0.66, 0.58, 1), smooth(0, 1, b.1)), min(1, b.0 * 0.95))
            color = mix(color, mix(Color(0.26, 0.93, 0.74), Color(0.50, 0.56, 1), smooth(0, 0.9, a.1)), min(1, a.0))
            color = mix(color, mix(Color(0.74, 0.58, 1), Color(0.98, 0.64, 0.86), smooth(0, 1, g.1)), min(1, g.0 * 0.94))
            color = mix(color, mix(Color(1, 0.56, 0.74), Color(1, 0.80, 0.60), smooth(0, 1, c.1)), min(1, c.0 * 0.95))
            color += 0.15 * (exp(-a.1 * 12) * a.0 + exp(-b.1 * 12) * b.0 + exp(-c.1 * 12) * c.0 + exp(-e.1 * 12) * e.0 + exp(-g.1 * 12) * g.0)
        }
        // Seen straight through a window, it has all its color.
        let gray = color.x * 0.299 + color.y * 0.587 + color.z * 0.114
        return mix(Color(repeating: gray), color, isNight ? 1.04 : 1.16)
    }
}
