import Foundation

/// What X11 calls the keys: the names that a screen far away takes for them, from a Mac's keyboard.
public enum Keysym {
    /// What the command key is for the other computer. On Linux, Control does what Command does on a Mac.
    public enum Command: Sendable {
        case control
        /// The key with the sign of the system on it, which opens its menus there.
        case system
    }

    public static let backspace: UInt32 = 0xff08
    public static let tab: UInt32 = 0xff09
    public static let `return`: UInt32 = 0xff0d
    public static let escape: UInt32 = 0xff1b
    public static let insert: UInt32 = 0xff63
    public static let delete: UInt32 = 0xffff
    public static let home: UInt32 = 0xff50
    public static let left: UInt32 = 0xff51
    public static let up: UInt32 = 0xff52
    public static let right: UInt32 = 0xff53
    public static let down: UInt32 = 0xff54
    public static let pageUp: UInt32 = 0xff55
    public static let pageDown: UInt32 = 0xff56
    public static let end: UInt32 = 0xff57
    /// Tab with Shift, which goes back.
    public static let backTab: UInt32 = 0xfe20
    /// Enter on the block of numbers.
    public static let enter: UInt32 = 0xff8d
    public static let space: UInt32 = 0x20
    public static let shiftLeft: UInt32 = 0xffe1
    public static let shiftRight: UInt32 = 0xffe2
    public static let controlLeft: UInt32 = 0xffe3
    public static let controlRight: UInt32 = 0xffe4
    public static let capsLock: UInt32 = 0xffe5
    public static let altLeft: UInt32 = 0xffe9
    public static let altRight: UInt32 = 0xffea
    public static let systemLeft: UInt32 = 0xffeb
    public static let systemRight: UInt32 = 0xffec

    /// F1 is the first, up to F35.
    public static func function(_ number: Int) -> UInt32? {
        (1...35).contains(number) ? 0xffbd + UInt32(number) : nil
    }

    /// What X11 calls a letter or a sign, as a key writes it without Control and Command. nil if no key does.
    public static func of(_ scalar: Unicode.Scalar) -> UInt32? {
        switch scalar.value {
        case 0x08, 0x7F: return backspace
        case 0x09: return tab
        case 0x0A, 0x0D: return `return`
        case 0x1B: return escape
        // Two that only a Mac writes: Enter on the block of numbers, and Tab with Shift.
        case 0x03: return enter
        case 0x19: return backTab
        case 0x20...0x7E, 0xA0...0xFF: return scalar.value
        case 0x00...0x1F, 0x80...0x9F: return nil
        // What AppKit writes for the keys that write nothing: the arrows first, then F1 and so on.
        case 0xF700: return up
        case 0xF701: return down
        case 0xF702: return left
        case 0xF703: return right
        case 0xF704...0xF726: return function(Int(scalar.value) - 0xF703)
        case 0xF727, 0xF746: return insert
        case 0xF728: return delete
        case 0xF729: return home
        case 0xF72B: return end
        case 0xF72C: return pageUp
        case 0xF72D: return pageDown
        case 0xF700...0xF8FF: return nil
        default: return 0x0100_0000 + scalar.value
        }
    }

    /// What X11 calls a key that writes no letter, by the number macOS has for the key. nil for the other keys.
    public static func of(key: UInt16, command: Command = .control) -> UInt32? {
        switch key {
        case 36: return `return`
        case 48: return tab
        case 49: return space
        case 51: return backspace
        case 53: return escape
        case 54: return command == .control ? controlRight : systemRight
        case 55: return command == .control ? controlLeft : systemLeft
        case 56: return shiftLeft
        case 57: return capsLock
        case 58: return altLeft
        case 59: return controlLeft
        case 60: return shiftRight
        case 61: return altRight
        case 62: return controlRight
        case 76: return enter
        // The keys of the top row aren't numbered in their order.
        case 122: return function(1)
        case 120: return function(2)
        case 99: return function(3)
        case 118: return function(4)
        case 96: return function(5)
        case 97: return function(6)
        case 98: return function(7)
        case 100: return function(8)
        case 101: return function(9)
        case 109: return function(10)
        case 103: return function(11)
        case 111: return function(12)
        case 105: return function(13)
        case 107: return function(14)
        case 113: return function(15)
        case 106: return function(16)
        case 64: return function(17)
        case 79: return function(18)
        case 80: return function(19)
        case 90: return function(20)
        // A keyboard for a PC has Insert where a Mac has Help.
        case 114: return insert
        case 115: return home
        case 116: return pageUp
        case 117: return delete
        case 119: return end
        case 121: return pageDown
        case 123: return left
        case 124: return right
        case 125: return down
        case 126: return up
        default: return nil
        }
    }
}
