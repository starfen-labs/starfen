import Foundation
import zlib

/// The screen of another computer, as VNC tells it (RFC 6143). What the server sent goes in, and out come
/// what is different now and what to send back. It reads and writes nothing itself.
public struct RemoteScreen: Sendable {
    /// What is asked of the server.
    public struct Options: Sendable, Equatable {
        /// Whether the picture comes packed (ZRLE). Unpacked it is larger, and quicker to take in.
        public var compresses: Bool
        /// Whether the pointer's picture comes on its own, for whoever shows the screen to draw.
        public var ownsCursor: Bool
        /// Whether what is copied goes both ways as text in any language.
        public var sharesClipboard: Bool

        public init(compresses: Bool = true, ownsCursor: Bool = true, sharesClipboard: Bool = true) {
            self.compresses = compresses
            self.ownsCursor = ownsCursor
            self.sharesClipboard = sharesClipboard
        }
    }

    /// A part of the screen, in its pixels.
    public struct Area: Sendable, Equatable {
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public var isEmpty: Bool { width <= 0 || height <= 0 }

        /// The smallest area that both are in.
        public func joined(with other: Area) -> Area {
            if isEmpty { return other }
            if other.isEmpty { return self }
            let left = min(x, other.x), top = min(y, other.y)
            let right = max(x + width, other.x + other.width), bottom = max(y + height, other.y + other.height)
            return Area(x: left, y: top, width: right - left, height: bottom - top)
        }
    }

    /// The pointer as the other computer draws it.
    public struct Cursor: Sendable, Equatable {
        public var width: Int
        public var height: Int
        /// The pixel of it that points.
        public var hotX: Int
        public var hotY: Int
        /// Blue, green, red and how solid, for each pixel. Where it is clear, all four are 0.
        public var pixels: [UInt8]

        public init(width: Int, height: Int, hotX: Int, hotY: Int, pixels: [UInt8]) {
            self.width = width
            self.height = height
            self.hotX = hotX
            self.hotY = hotY
            self.pixels = pixels
        }
    }

    public enum Event: Sendable, Equatable {
        /// The screen is known: its size and its name. From now on the mouse and the keys can be sent.
        case ready
        /// It has another size now, and nothing of its picture yet.
        case resized
        /// This part of the picture is different.
        case changed(Area)
        /// The pointer looks different.
        case cursor
        /// Something was copied on the other side.
        case copied(String)
        case bell
    }

    public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
        /// What answers isn't a screen, or one from before version 3.3.
        case notAScreen
        /// It wants a password, and nobody has one here.
        case wantsPassword
        /// It said no, in its own words if it gave any.
        case refused(String)
        /// It sent something that makes no sense, with a few words on what.
        case broken(String)

        public var description: String {
            switch self {
            case .notAScreen: "What answers there isn’t a screen."
            case .wantsPassword: "The screen wants a password."
            case .refused(let words): words.isEmpty ? "The screen said no." : "The screen said no: \(words)"
            case .broken(let what): "The screen sent \(what)."
            }
        }
    }

    /// The most that goes either way when something is copied, in bytes. The server lets no more through.
    public static let mostCopied = 4 << 20
    /// The largest screen that is taken in: 8K.
    public static let mostPixels = 7680 * 4320

    public let options: Options
    public private(set) var width = 0
    public private(set) var height = 0
    public private(set) var name = ""
    /// Four bytes for each pixel, row after row: blue, green, red, and 255.
    public private(set) var pixels: [UInt8] = []
    public private(set) var cursor: Cursor?

    private enum Stage: Sendable, Equatable {
        case version
        /// The kinds of security it offers, from version 3.7 on.
        case kinds
        /// The one kind it decided on, in version 3.3.
        case kind
        case result
        /// Why it said no: its words follow.
        case reason
        case begin
        case open
        /// In an update, with so many parts to come. nil: until it says which one was the last.
        case update(left: Int?)
        /// Bytes that nobody needs are on their way.
        case skipping(left: Int)
        case failed(Problem)
    }

    private var stage = Stage.version
    /// The version that is spoken: 3, 7 or 8 after the 3.
    private var spoken = 8
    private var input: [UInt8] = []
    /// How much of `input` is read.
    private var at = 0
    private var output = Data()
    /// What an update changed so far.
    private var changed: Area?
    /// Whether all of the picture has to be asked for anew, as after another size.
    private var needsAll = false
    /// The one stream that all packed parts of the picture come through. A copy of the screen gets its own.
    private var packed = Inflater()
    /// Whether the server said that it takes copied text in any language.
    private var takesAnyText = false
    /// What was copied here last, for when the server asks for it.
    private var copiedHere: String?

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Whether the mouse, the keys and what was copied can be sent yet.
    public var isOpen: Bool {
        switch stage {
        case .open, .update, .skipping: true
        default: false
        }
    }

    // MARK: What comes

    /// Takes in what the server sent, however it was cut into pieces, and tells what came of it.
    public mutating func take(_ bytes: Data) throws -> [Event] {
        if case .failed(let problem) = stage { throw problem }
        bytes.withUnsafeBytes { input.append(contentsOf: $0) }
        var events: [Event] = []
        do {
            while try step(&events) {}
        } catch let problem as Problem {
            stage = .failed(problem)
            input = []
            at = 0
            throw problem
        }
        tidy()
        return events
    }

    /// What is to be sent to the server now.
    public mutating func drain() -> Data {
        defer { output = Data() }
        return output
    }

    /// Forgets what was read, without moving the rest more often than it has to.
    private mutating func tidy() {
        if at == input.count {
            input.removeAll(keepingCapacity: input.capacity <= 8 << 20)
            at = 0
        } else if at >= 1 << 16 {
            input.removeFirst(at)
            at = 0
        }
    }

    private var left: Int { input.count - at }
    private func byte(_ offset: Int) -> Int { Int(input[at + offset]) }
    private func short(_ offset: Int) -> Int { Int(input[at + offset]) << 8 | Int(input[at + offset + 1]) }
    private func long(_ offset: Int) -> UInt32 {
        UInt32(input[at + offset]) << 24 | UInt32(input[at + offset + 1]) << 16 | UInt32(input[at + offset + 2]) << 8 | UInt32(input[at + offset + 3])
    }

    /// Reads the next thing, if all of it is there. false: more has to come first.
    private mutating func step(_ events: inout [Event]) throws -> Bool {
        switch stage {
        case .version:
            return try hearVersion()
        case .kinds:
            guard left >= 1 else { return false }
            let count = byte(0)
            if count == 0 {
                at += 1
                stage = .reason
                return true
            }
            guard left >= 1 + count else { return false }
            let offered = input[(at + 1)..<(at + 1 + count)]
            at += 1 + count
            guard offered.contains(1) else { throw Problem.wantsPassword }
            output.append(1)
            // Before 3.8, nothing more is said about no password.
            if spoken >= 8 { stage = .result } else { begin() }
            return true
        case .kind:
            guard left >= 4 else { return false }
            let kind = long(0)
            at += 4
            switch kind {
            case 0: stage = .reason
            case 1: begin()
            default: throw Problem.wantsPassword
            }
            return true
        case .result:
            guard left >= 4 else { return false }
            let result = long(0)
            at += 4
            if result == 0 {
                begin()
            } else if spoken >= 8 {
                stage = .reason
            } else {
                throw Problem.refused("")
            }
            return true
        case .reason:
            guard left >= 4 else { return false }
            let size = Int(long(0))
            guard size <= 1 << 16 else { throw Problem.refused("") }
            guard left >= 4 + size else { return false }
            throw Problem.refused(String(decoding: input[(at + 4)..<(at + 4 + size)], as: UTF8.self))
        case .begin:
            return try hearBeginning(&events)
        case .open:
            return try hearMessage(&events)
        case .update(let rest):
            return try hearPart(rest, &events)
        case .skipping(let rest):
            guard left > 0 else { return false }
            let skipped = min(left, rest)
            at += skipped
            stage = skipped == rest ? .open : .skipping(left: rest - skipped)
            return true
        case .failed(let problem):
            throw problem
        }
    }

    private mutating func hearVersion() throws -> Bool {
        guard left >= 12 else { return false }
        let line = Array(input[at..<(at + 12)])
        // It reads `RFB 003.008` and a new line.
        guard line.starts(with: Array("RFB ".utf8)), line[7] == 0x2E, line[11] == 0x0A,
              let major = Int(String(decoding: line[4..<7], as: UTF8.self)),
              let minor = Int(String(decoding: line[8..<11], as: UTF8.self)),
              major > 3 || (major == 3 && minor >= 3) else { throw Problem.notAScreen }
        at += 12
        spoken = major > 3 || minor >= 8 ? 8 : minor == 7 ? 7 : 3
        output.append(Data("RFB 003.00\(spoken)\n".utf8))
        stage = spoken == 3 ? .kind : .kinds
        return true
    }

    /// Says that others may look too, and waits for what the screen is like.
    private mutating func begin() {
        output.append(1)
        stage = .begin
    }

    private mutating func hearBeginning(_ events: inout [Event]) throws -> Bool {
        guard left >= 24 else { return false }
        let size = Int(long(20))
        guard size <= 1 << 16 else { throw Problem.broken("a name that is too long") }
        guard left >= 24 + size else { return false }
        let (wide, high) = (short(0), short(2))
        guard wide * high <= RemoteScreen.mostPixels else { throw Problem.broken("a size that is too large, \(wide) by \(high)") }
        name = String(decoding: input[(at + 24)..<(at + 24 + size)], as: UTF8.self)
        at += 24 + size
        width = wide
        height = high
        pixels = RemoteScreen.blank(wide, high)
        output.append(RemoteScreen.format)
        output.append(wishes)
        output.append(RemoteScreen.request(incremental: false, Area(x: 0, y: 0, width: wide, height: high)))
        stage = .open
        events.append(.ready)
        return true
    }

    private mutating func hearMessage(_ events: inout [Event]) throws -> Bool {
        guard left >= 1 else { return false }
        switch byte(0) {
        case 0:
            guard left >= 4 else { return false }
            let count = short(2)
            at += 4
            changed = nil
            stage = .update(left: count == 0xFFFF ? nil : count)
            if count == 0 { finish(&events) }
            return true
        case 1:
            // Colors by number, which nobody asked for.
            guard left >= 6 else { return false }
            let size = 6 + short(4) * 6
            guard left >= size else { return false }
            at += size
            return true
        case 2:
            at += 1
            events.append(.bell)
            return true
        case 3:
            return hearCopied(&events)
        case let other:
            throw Problem.broken("a message that nobody knows, \(other)")
        }
    }

    /// An update is over: what changed is told, and the next one is asked for.
    private mutating func finish(_ events: inout [Event]) {
        if let changed, !changed.isEmpty { events.append(.changed(changed)) }
        changed = nil
        output.append(RemoteScreen.request(incremental: !needsAll, Area(x: 0, y: 0, width: width, height: height)))
        needsAll = false
        stage = .open
    }

    // MARK: The picture

    /// One part of an update: where it is, how it is written, and then the part itself.
    private mutating func hearPart(_ rest: Int?, _ events: inout [Event]) throws -> Bool {
        guard left >= 12 else { return false }
        let area = Area(x: short(0), y: short(2), width: short(4), height: short(6))
        let kind = Int32(bitPattern: long(8))
        switch kind {
        case 0:
            try check(area)
            let size = area.width * area.height * 4
            guard left >= 12 + size else { return false }
            paint(rawAt: at + 12, area)
            at += 12 + size
            changed = changed?.joined(with: area) ?? area
        case 1:
            try check(area)
            guard left >= 16 else { return false }
            let from = Area(x: short(12), y: short(14), width: area.width, height: area.height)
            try check(from)
            move(from, to: area)
            at += 16
            changed = changed?.joined(with: area) ?? area
        case 16:
            try check(area)
            guard left >= 16 else { return false }
            let size = Int(long(12))
            let most = RemoteScreen.mostUnpacked(area)
            // Packing makes what can't be packed a little larger, and never much.
            guard size <= most + most / 512 + 1024 else { throw Problem.broken("too much for a part of the picture") }
            guard left >= 16 + size else { return false }
            try paint(packedAt: at + 16, size, area, atMost: most)
            at += 16 + size
            changed = changed?.joined(with: area) ?? area
        case -239:
            guard area.width <= 2048, area.height <= 2048 else { throw Problem.broken("a pointer that is too large") }
            let (colors, mask) = (area.width * area.height * 4, (area.width + 7) / 8 * area.height)
            guard left >= 12 + colors + mask else { return false }
            cursor = pointer(at: at + 12, area)
            at += 12 + colors + mask
            events.append(.cursor)
        case -223:
            guard area.width * area.height <= RemoteScreen.mostPixels else {
                throw Problem.broken("a size that is too large, \(area.width) by \(area.height)")
            }
            at += 12
            width = area.width
            height = area.height
            pixels = RemoteScreen.blank(width, height)
            changed = nil
            needsAll = true
            events.append(.resized)
        case -224:
            at += 12
            finish(&events)
            return true
        default:
            throw Problem.broken("a part of the picture in a way that nobody asked for, \(kind)")
        }
        if let rest {
            if rest <= 1 { finish(&events) } else { stage = .update(left: rest - 1) }
        }
        return true
    }

    private func check(_ area: Area) throws {
        guard area.x + area.width <= width, area.y + area.height <= height else {
            throw Problem.broken("a part of the picture that lies outside of it")
        }
    }

    /// A screen of some size with nothing on it yet.
    private static func blank(_ width: Int, _ height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var black: [UInt8] = [0, 0, 0, 255]
        pixels.withUnsafeMutableBytes { room in
            if let first = room.baseAddress { memset_pattern4(first, &black, room.count) }
        }
        return pixels
    }

    /// Plain pixels: four bytes each, as they are kept here. Only the fourth byte is nothing on its way.
    private mutating func paint(rawAt start: Int, _ area: Area) {
        guard !area.isEmpty else { return }
        let all = width
        input.withUnsafeBytes { source in
            pixels.withUnsafeMutableBufferPointer { target in
                guard let from = source.baseAddress, let to = target.baseAddress else { return }
                let size = area.width * 4
                for row in 0..<area.height {
                    let place = ((area.y + row) * all + area.x) * 4
                    memcpy(to + place, from + start + row * size, size)
                    var solid = place + 3
                    let end = place + size
                    while solid < end {
                        to[solid] = 255
                        solid += 4
                    }
                }
            }
        }
    }

    /// A part of the picture that is somewhere else now, as when a window moves.
    private mutating func move(_ from: Area, to area: Area) {
        guard !area.isEmpty else { return }
        let all = width
        pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            for step in 0..<area.height {
                // Rows that lie over each other are taken in the order that reads each one before it is written.
                let row = from.y < area.y ? area.height - 1 - step : step
                memmove(base + ((area.y + row) * all + area.x) * 4, base + ((from.y + row) * all + from.x) * 4, area.width * 4)
            }
        }
    }

    /// The pointer's picture: its pixels, and then a bit for each that says whether it is there at all.
    private func pointer(at start: Int, _ area: Area) -> Cursor {
        let (wide, high) = (area.width, area.height)
        var picture = [UInt8](repeating: 0, count: wide * high * 4)
        let mask = start + wide * high * 4
        let line = (wide + 7) / 8
        for y in 0..<high {
            for x in 0..<wide where input[mask + y * line + x / 8] & (0x80 >> UInt8(x % 8)) != 0 {
                let place = (y * wide + x) * 4
                picture[place] = input[start + place]
                picture[place + 1] = input[start + place + 1]
                picture[place + 2] = input[start + place + 2]
                picture[place + 3] = 255
            }
        }
        return Cursor(width: wide, height: high, hotX: area.x, hotY: area.y, pixels: picture)
    }

    // MARK: Packed (ZRLE)

    /// The most that a packed part can unpack to: four bytes for each pixel, and for each tile how it is
    /// written and up to 127 colors, which a server may list again in every tile, however small it is.
    private static func mostUnpacked(_ area: Area) -> Int {
        area.width * area.height * 4 + ((area.width + 63) / 64) * ((area.height + 63) / 64) * 382
    }

    /// Unpacks a part of the picture and paints its tiles, 64 pixels wide and high, row after row.
    private mutating func paint(packedAt start: Int, _ size: Int, _ area: Area, atMost most: Int) throws {
        if !isKnownUniquelyReferenced(&packed) {
            guard let own = packed.copy() else { throw Problem.broken("a packed part of the picture that can’t be unpacked") }
            packed = own
        }
        let unpacked = input.withUnsafeBytes { packed.take(UnsafeRawBufferPointer(rebasing: $0[start..<(start + size)]), atMost: most) }
        guard let unpacked else { throw Problem.broken("a packed part of the picture that can’t be unpacked") }
        guard !area.isEmpty else { return }
        let all = width
        let problem: String? = unpacked.withUnsafeBufferPointer { data in
            pixels.withUnsafeMutableBytes { raw in
                raw.withMemoryRebound(to: UInt32.self) { words in
                    var tiles = Tiles(data: data, words: words, all: all)
                    return tiles.paint(area)
                }
            }
        }
        if let problem { throw Problem.broken(problem) }
    }

    // MARK: What is copied

    private static let ofText: UInt32 = 1
    private static let caps: UInt32 = 1 << 24
    private static let asks: UInt32 = 1 << 25
    private static let peeks: UInt32 = 1 << 26
    private static let offers: UInt32 = 1 << 27
    private static let gives: UInt32 = 1 << 28

    /// Something was copied on the other side. With a size below zero, it is said in the newer way.
    private mutating func hearCopied(_ events: inout [Event]) -> Bool {
        guard left >= 8 else { return false }
        let length = Int32(bitPattern: long(4))
        let size = Int(length.magnitude)
        guard size <= RemoteScreen.mostCopied + 1024 else {
            at += 8
            stage = .skipping(left: size)
            return true
        }
        guard left >= 8 + size else { return false }
        let content = Array(input[(at + 8)..<(at + 8 + size)])
        at += 8 + size
        if length >= 0 {
            // The old way knows only Latin letters, a byte for each.
            events.append(.copied(String(String.UnicodeScalarView(content.map { Unicode.Scalar($0) }))))
        } else if options.sharesClipboard, size >= 4 {
            hearClipboard(content, &events)
        }
        return true
    }

    /// The newer way (see "Extended Clipboard" in the protocol): each side says what it has, and asks for it.
    private mutating func hearClipboard(_ content: [UInt8], _ events: inout [Event]) {
        let flags = UInt32(content[0]) << 24 | UInt32(content[1]) << 16 | UInt32(content[2]) << 8 | UInt32(content[3])
        if flags & RemoteScreen.caps != 0 {
            takesAnyText = true
            let all = RemoteScreen.caps | RemoteScreen.ofText | RemoteScreen.asks | RemoteScreen.peeks | RemoteScreen.offers | RemoteScreen.gives
            // Text up to this size may come without being asked for.
            output.append(RemoteScreen.clipboard(all, RemoteScreen.bytes(UInt32(1 << 20))))
        } else if flags & RemoteScreen.gives != 0 {
            guard let unpacked = content.withUnsafeBytes({ Inflater().take(UnsafeRawBufferPointer(rebasing: $0[4...]), atMost: RemoteScreen.mostCopied + 64) }) else { return }
            if let text = RemoteScreen.given(unpacked, flags) { events.append(.copied(text)) }
        } else if flags & RemoteScreen.offers != 0 {
            if flags & RemoteScreen.ofText != 0 { output.append(RemoteScreen.clipboard(RemoteScreen.asks | RemoteScreen.ofText)) }
        } else if flags & RemoteScreen.asks != 0 {
            if flags & RemoteScreen.ofText != 0, let copiedHere, let given = RemoteScreen.give(copiedHere) { output.append(given) }
        } else if flags & RemoteScreen.peeks != 0 {
            output.append(RemoteScreen.clipboard(RemoteScreen.offers | (copiedHere == nil ? 0 : RemoteScreen.ofText)))
        }
    }

    /// The text in what was given: each kind comes as its size and its bytes, and text is the first.
    private static func given(_ unpacked: [UInt8], _ flags: UInt32) -> String? {
        var place = 0
        for kind in 0..<16 where flags & (1 << UInt32(kind)) != 0 {
            guard unpacked.count - place >= 4 else { return nil }
            let size = Int(unpacked[place]) << 24 | Int(unpacked[place + 1]) << 16 | Int(unpacked[place + 2]) << 8 | Int(unpacked[place + 3])
            place += 4
            guard unpacked.count - place >= size else { return nil }
            if kind == 0 {
                var text = unpacked[place..<(place + size)]
                while text.last == 0 { text.removeLast() }
                return String(decoding: text, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            }
            place += size
        }
        return nil
    }

    /// Something was copied here: the bytes that tell the server, or none if it is too much or too early.
    public mutating func copy(_ text: String) -> Data {
        guard isOpen else { return Data() }
        guard takesAnyText else { return RemoteScreen.cut(text) }
        guard let given = RemoteScreen.give(text) else { return Data() }
        copiedHere = text
        // First that there is something, and then the text itself, so that nothing has to be asked.
        return RemoteScreen.clipboard(RemoteScreen.offers | RemoteScreen.ofText) + given
    }

    /// A text, as the newer way gives it: its size and its bytes with a zero at the end, packed.
    private static func give(_ text: String) -> Data? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        let words = Array(lines.utf8) + [0]
        guard words.count <= mostCopied / 2, let packed = Inflater.pack(Array(bytes(UInt32(words.count))) + words),
              packed.count + 4 <= mostCopied else { return nil }
        return clipboard(gives | ofText, Data(packed))
    }

    private static func bytes(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    /// A message of the newer way: what it is about, and what goes with it. Its size is told below zero.
    private static func clipboard(_ flags: UInt32, _ content: Data = Data()) -> Data {
        var message = Data([6, 0, 0, 0])
        message.append(bytes(UInt32(bitPattern: -Int32(content.count + 4))))
        message.append(bytes(flags))
        message.append(content)
        return message
    }

    // MARK: What is sent

    /// Four bytes for each pixel: blue, green, red, and nothing.
    private static let format = Data([0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0])

    /// The ways that the picture may come in, the dearest first, and what else is understood.
    private var wishes: Data {
        var kinds: [Int32] = options.compresses ? [16, 1, 0] : [1, 0]
        if options.ownsCursor { kinds.append(-239) }
        kinds += [-223, -224]
        if options.sharesClipboard { kinds.append(Int32(bitPattern: 0xC0A1_E5CE)) }
        var message = Data([2, 0, UInt8(kinds.count >> 8), UInt8(kinds.count & 0xFF)])
        for kind in kinds { message.append(RemoteScreen.bytes(UInt32(bitPattern: kind))) }
        return message
    }

    /// Asks for a part of the picture: all of it, or only what is different since the last time.
    public static func request(incremental: Bool, _ area: Area) -> Data {
        var message = Data([3, incremental ? 1 : 0])
        for value in [area.x, area.y, area.width, area.height] {
            let value = UInt16(clamping: value)
            message.append(contentsOf: [UInt8(value >> 8), UInt8(value & 0xFF)])
        }
        return message
    }

    /// Where the mouse is, and which of its buttons are down: a bit each, the left one first.
    public static func pointer(x: Int, y: Int, buttons: UInt8) -> Data {
        let (x, y) = (UInt16(clamping: x), UInt16(clamping: y))
        return Data([5, buttons, UInt8(x >> 8), UInt8(x & 0xFF), UInt8(y >> 8), UInt8(y & 0xFF)])
    }

    /// A key goes down or comes up, by the name that X11 has for it.
    public static func key(_ keysym: UInt32, isDown: Bool) -> Data {
        Data([4, isDown ? 1 : 0, 0, 0]) + bytes(keysym)
    }

    /// Something was copied here, said the old way: only Latin letters get through. None if it is too much.
    public static func cut(_ text: String) -> Data {
        let letters = text.unicodeScalars.map { $0.value <= 0xFF ? UInt8($0.value) : UInt8(ascii: "?") }
        guard letters.count <= mostCopied else { return Data() }
        return Data([6, 0, 0, 0]) + bytes(UInt32(letters.count)) + Data(letters)
    }
}

/// The tiles of a packed part of the picture: each says how it is written, and then its pixels.
private struct Tiles {
    let data: UnsafeBufferPointer<UInt8>
    let words: UnsafeMutableBufferPointer<UInt32>
    /// How wide the whole picture is.
    let all: Int
    /// How much of `data` is read.
    var at = 0

    /// Paints them all. Returns what was wrong, if something was.
    mutating func paint(_ area: RemoteScreen.Area) -> String? {
        let colors = UnsafeMutablePointer<UInt32>.allocate(capacity: 128)
        defer { colors.deallocate() }
        var top = area.y
        while top < area.y + area.height {
            let high = min(64, area.y + area.height - top)
            var left = area.x
            while left < area.x + area.width {
                let wide = min(64, area.x + area.width - left)
                if let problem = tile(left, top, wide, high, colors) { return problem }
                left += 64
            }
            top += 64
        }
        return nil
    }

    /// A pixel on its way is three bytes: blue, green and red. Here it gets a fourth, 255.
    private func color(_ place: Int) -> UInt32 {
        (UInt32(data[place]) | UInt32(data[place + 1]) << 8 | UInt32(data[place + 2]) << 16 | 0xFF00_0000).littleEndian
    }

    /// So many pixels of one color, from the tile's pixel of some number on, row after row.
    private func fill(_ color: UInt32, from first: Int, count: Int, _ left: Int, _ top: Int, _ wide: Int) {
        var (next, rest) = (first, count)
        while rest > 0 {
            let column = next % wide
            let run = min(rest, wide - column)
            var place = (top + next / wide) * all + left + column
            let end = place + run
            while place < end {
                words[place] = color
                place += 1
            }
            next += run
            rest -= run
        }
    }

    /// How long a run is: one more than the sum of its bytes, of which the last is the first below 255.
    private mutating func run() -> Int? {
        var length = 1
        while at < data.count {
            let more = Int(data[at])
            at += 1
            length += more
            if more != 255 { return length }
        }
        return nil
    }

    private mutating func tile(_ left: Int, _ top: Int, _ wide: Int, _ high: Int, _ colors: UnsafeMutablePointer<UInt32>) -> String? {
        let short = "a packed part of the picture that ends too early"
        guard at < data.count else { return short }
        let kind = Int(data[at])
        at += 1
        let pixels = wide * high
        switch kind {
        case 0:
            guard data.count - at >= pixels * 3 else { return short }
            for row in 0..<high {
                var place = (top + row) * all + left
                let end = place + wide
                while place < end {
                    words[place] = color(at)
                    at += 3
                    place += 1
                }
            }
        case 1:
            guard data.count - at >= 3 else { return short }
            fill(color(at), from: 0, count: pixels, left, top, wide)
            at += 3
        case 2...16:
            // A few colors, and for each pixel the number of its color, in as few bits as hold it.
            guard data.count - at >= kind * 3 else { return short }
            for number in 0..<kind { colors[number] = color(at + number * 3) }
            at += kind * 3
            let bits = kind == 2 ? 1 : kind <= 4 ? 2 : 4
            let line = (wide * bits + 7) / 8
            guard data.count - at >= line * high else { return short }
            for row in 0..<high {
                var place = (top + row) * all + left
                let end = place + wide
                var next = at + row * line
                while place < end {
                    let packed = Int(data[next])
                    next += 1
                    var shift = 8 - bits
                    while shift >= 0, place < end {
                        let number = (packed >> shift) & ((1 << bits) - 1)
                        guard number < kind else { return "a color that isn’t among those of its tile" }
                        words[place] = colors[number]
                        place += 1
                        shift -= bits
                    }
                }
            }
            at += line * high
        case 128:
            // Runs: a color, and how many pixels have it.
            var done = 0
            while done < pixels {
                guard data.count - at >= 3 else { return short }
                let shade = color(at)
                at += 3
                guard let length = run() else { return short }
                guard length <= pixels - done else { return "a run that is longer than its tile" }
                fill(shade, from: done, count: length, left, top, wide)
                done += length
            }
        case 130...255:
            // Runs of a few colors: the number of the color, and a length only if it is more than one.
            let count = kind - 128
            guard data.count - at >= count * 3 else { return short }
            for number in 0..<count { colors[number] = color(at + number * 3) }
            at += count * 3
            var done = 0
            while done < pixels {
                guard at < data.count else { return short }
                let packed = Int(data[at])
                at += 1
                guard packed & 127 < count else { return "a color that isn’t among those of its tile" }
                var length = 1
                if packed & 128 != 0 {
                    guard let long = run() else { return short }
                    length = long
                }
                guard length <= pixels - done else { return "a run that is longer than its tile" }
                fill(colors[packed & 127], from: done, count: length, left, top, wide)
                done += length
            }
        default:
            return "a tile in a way that nobody knows, \(kind)"
        }
        return nil
    }
}

/// One zlib stream. It goes on for as long as its connection: what it unpacked is what the next part builds on.
/// Only the one screen that holds it reads from it, which is what makes it safe to hand around.
private final class Inflater: @unchecked Sendable {
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var isOpen = false

    init() {
        stream.initialize(to: z_stream())
    }

    deinit {
        if isOpen { inflateEnd(stream) }
        stream.deinitialize(count: 1)
        stream.deallocate()
    }

    /// The same stream once more, as far as it is, for a copy of the screen that goes its own way.
    func copy() -> Inflater? {
        let other = Inflater()
        guard isOpen else { return other }
        guard inflateCopy(other.stream, stream) == Z_OK else { return nil }
        other.isOpen = true
        return other
    }

    /// Unpacks what came, to at most so many bytes. nil if it is more, or if it isn't zlib.
    func take(_ packed: UnsafeRawBufferPointer, atMost most: Int) -> [UInt8]? {
        guard let source = packed.baseAddress, !packed.isEmpty else { return [] }
        if !isOpen {
            guard inflateInit_(stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
            isOpen = true
        }
        var isBroken = false
        let unpacked = [UInt8](unsafeUninitializedCapacity: most + 1) { room, count in
            stream.pointee.next_in = UnsafeMutablePointer(mutating: source.assumingMemoryBound(to: Bytef.self))
            stream.pointee.avail_in = uInt(packed.count)
            stream.pointee.next_out = room.baseAddress
            stream.pointee.avail_out = uInt(room.count)
            while stream.pointee.avail_in > 0, stream.pointee.avail_out > 0 {
                let status = inflate(stream, Z_SYNC_FLUSH)
                // No more room, or no more to read: both end it without being wrong.
                if status == Z_STREAM_END || status == Z_BUF_ERROR { break }
                if status != Z_OK {
                    isBroken = true
                    break
                }
            }
            count = room.count - Int(stream.pointee.avail_out)
            stream.pointee.next_in = nil
            stream.pointee.avail_in = 0
            stream.pointee.next_out = nil
            stream.pointee.avail_out = 0
        }
        return isBroken || unpacked.count > most ? nil : unpacked
    }

    /// Packs bytes into a zlib stream of their own.
    static func pack(_ bytes: [UInt8]) -> [UInt8]? {
        var size = compressBound(uLong(bytes.count))
        var packed = [UInt8](repeating: 0, count: Int(size))
        guard compress2(&packed, &size, bytes, uLong(bytes.count), 6) == Z_OK else { return nil }
        packed.removeLast(packed.count - Int(size))
        return packed
    }
}
