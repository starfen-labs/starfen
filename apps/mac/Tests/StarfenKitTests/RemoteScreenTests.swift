import Foundation
import IOSurface
import Testing
import StarfenKit
import zlib

/// A zlib stream as a server keeps it for one connection: each part ends so that it can be read alone.
private final class Packer {
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)

    init() {
        stream.initialize(to: z_stream())
        deflateInit_(stream, 6, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
    }

    deinit {
        deflateEnd(stream)
        stream.deallocate()
    }

    func pack(_ bytes: [UInt8]) -> [UInt8] {
        var bytes = bytes
        var packed = [UInt8](repeating: 0, count: Int(deflateBound(stream, uLong(bytes.count))) + 64)
        let size = packed.count
        let written: Int = bytes.withUnsafeMutableBufferPointer { source in
            packed.withUnsafeMutableBufferPointer { room in
                stream.pointee.next_in = source.baseAddress
                stream.pointee.avail_in = uInt(source.count)
                stream.pointee.next_out = room.baseAddress
                stream.pointee.avail_out = uInt(room.count)
                deflate(stream, Z_SYNC_FLUSH)
                return size - Int(stream.pointee.avail_out)
            }
        }
        return Array(packed[..<written])
    }
}

/// Unpacks a zlib stream that is whole.
private func unpack(_ packed: [UInt8]) -> [UInt8] {
    var size = uLong(1 << 20)
    var bytes = [UInt8](repeating: 0, count: Int(size))
    guard uncompress(&bytes, &size, packed, uLong(packed.count)) == Z_OK else { return [] }
    return Array(bytes[..<Int(size)])
}

/// Numbers that look thrown, and are the same every time.
private struct Dice {
    var seed: UInt64 = 88_172_645_463_325_252

    mutating func below(_ limit: Int) -> Int {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return Int(seed % UInt64(max(1, limit)))
    }
}

private func u16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
private func u32(_ value: UInt32) -> [UInt8] { [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
private func s32(_ value: Int32) -> [UInt8] { u32(UInt32(bitPattern: value)) }

/// What a server says first: its version, that it wants no password, and what its screen is like.
private func hello(_ width: Int, _ height: Int, name: String = "screen") -> [UInt8] {
    Array("RFB 003.008\n".utf8) + [1, 1] + u32(0) + beginning(width, height, name: name)
}

private func beginning(_ width: Int, _ height: Int, name: String = "screen") -> [UInt8] {
    u16(width) + u16(height) + [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0] + u32(UInt32(name.utf8.count)) + Array(name.utf8)
}

/// One part of an update: where it is, how it is written, and the part itself.
private func part(_ x: Int, _ y: Int, _ wide: Int, _ high: Int, _ kind: Int32, _ content: [UInt8] = []) -> [UInt8] {
    u16(x) + u16(y) + u16(wide) + u16(high) + s32(kind) + content
}

private func update(_ parts: [[UInt8]], count: Int? = nil) -> [UInt8] {
    [0, 0] + u16(count ?? parts.count) + parts.flatMap { $0 }
}

/// What a client sends to ask for the picture of a screen of some size: all of it, or what is different.
private func asked(_ wide: Int, _ high: Int, all: Bool = false) -> [UInt8] {
    let size: [UInt8] = u16(wide) + u16(high)
    return [3, all ? 0 : 1, 0, 0, 0, 0] + size
}

/// What a client says about what was copied, in the newer way.
private func told(_ flags: UInt32, _ content: [UInt8] = []) -> [UInt8] {
    let size: [UInt8] = s32(-Int32(content.count + 4))
    return [6, 0, 0, 0] + size + u32(flags) + content
}

/// A screen that said hello, with nothing left to send.
private func opened(_ width: Int, _ height: Int, _ options: RemoteScreen.Options = .init()) throws -> RemoteScreen {
    var screen = RemoteScreen(options: options)
    _ = try screen.take(Data(hello(width, height)))
    _ = screen.drain()
    return screen
}

/// A color as 0xRRGGBB, in the three bytes that go over the line: blue, green, red.
private func bgr(_ color: UInt32) -> [UInt8] { [UInt8(color & 0xFF), UInt8(color >> 8 & 0xFF), UInt8(color >> 16 & 0xFF)] }

/// The same in four bytes, of which the last means nothing on the way.
private func plain(_ colors: [UInt32]) -> [UInt8] { colors.flatMap { bgr($0) + [7] } }

private func pixel(_ screen: RemoteScreen, _ x: Int, _ y: Int) -> [UInt8] {
    let place = (y * screen.width + x) * 4
    return Array(screen.pixels[place..<(place + 4)])
}

/// What the screen shows where a picture should be, and whether all around it is still black.
private func shows(_ screen: RemoteScreen, _ area: RemoteScreen.Area, _ picture: (Int, Int) -> UInt32) -> Bool {
    for y in 0..<screen.height {
        for x in 0..<screen.width {
            let isInside = x >= area.x && x < area.x + area.width && y >= area.y && y < area.y + area.height
            let expected = isInside ? bgr(picture(x - area.x, y - area.y)) + [255] : [0, 0, 0, 255]
            if pixel(screen, x, y) != expected { return false }
        }
    }
    return true
}

// MARK: Packed tiles, as a server writes them

private func runLength(_ length: Int) -> [UInt8] {
    var rest = length - 1
    var bytes: [UInt8] = []
    while rest >= 255 {
        bytes.append(255)
        rest -= 255
    }
    return bytes + [UInt8(rest)]
}

/// The pixels as runs: a color, and how many in a row have it.
private func stretches(_ pixels: [UInt32]) -> [(UInt32, Int)] {
    var all: [(UInt32, Int)] = []
    for color in pixels {
        if let last = all.last, last.0 == color {
            all[all.count - 1].1 += 1
        } else {
            all.append((color, 1))
        }
    }
    return all
}

/// How a tile is written. `colors` are the few colors of a tile that has a list of them.
private enum Way: String, CaseIterable, Sendable {
    case raw, solid, two, three, four, five, sixteen, runs, fewRuns, manyRuns

    var colors: [UInt32] {
        switch self {
        case .two: [0x102030, 0xF0E0D0]
        case .three: [0x102030, 0xF0E0D0, 0x00FF00]
        case .four, .fewRuns, .runs: [0x102030, 0xF0E0D0, 0x00FF00, 0x0000FF]
        case .five: [0x102030, 0xF0E0D0, 0x00FF00, 0x0000FF, 0xFF0000]
        case .sixteen: (0..<16).map { UInt32($0) * 0x0F1011 }
        case .manyRuns: (0..<127).map { UInt32($0) * 0x020304 + 1 }
        case .raw, .solid: []
        }
    }

    /// The picture that suits this way, by the place of a pixel in it.
    func picture(_ x: Int, _ y: Int) -> UInt32 {
        let colors = colors
        switch self {
        case .raw:
            return UInt32(x * 3 + y * 7) * 0x010203 & 0xFFFFFF
        case .solid:
            return [0xAA0000, 0x00BB00, 0x0000CC, 0x112233][x / 64 + y / 64 * 2]
        case .two, .three, .four, .five, .sixteen:
            return colors[(x + 2 * y) % colors.count]
        case .runs, .fewRuns:
            // Runs of 256 and of 512 pixels in a wide tile, then of one pixel, then of five.
            if y < 4 { return colors[0] }
            if y < 12 { return colors[1] }
            if y < 16 { return colors[2 + x % 2] }
            return colors[(x / 5 + y) % 4]
        case .manyRuns:
            return colors[(x / 3 + y) % 127]
        }
    }

    func tile(_ pixels: [UInt32], wide: Int) -> [UInt8] {
        let colors = colors
        switch self {
        case .raw:
            return [0] + pixels.flatMap(bgr)
        case .solid:
            return [1] + bgr(pixels[0])
        case .two, .three, .four, .five, .sixteen:
            let bits = colors.count == 2 ? 1 : colors.count <= 4 ? 2 : 4
            var bytes = [UInt8(colors.count)] + colors.flatMap(bgr)
            for row in stride(from: 0, to: pixels.count, by: wide) {
                var (byte, used) = (0, 0)
                for color in pixels[row..<(row + wide)] {
                    byte = byte << bits | (colors.firstIndex(of: color) ?? 0)
                    used += bits
                    if used == 8 {
                        bytes.append(UInt8(byte))
                        (byte, used) = (0, 0)
                    }
                }
                // What is left of a row's last byte stays empty.
                if used > 0 { bytes.append(UInt8(byte << (8 - used))) }
            }
            return bytes
        case .runs:
            return [128] + stretches(pixels).flatMap { bgr($0.0) + runLength($0.1) }
        case .fewRuns, .manyRuns:
            var bytes = [UInt8(128 + colors.count)] + colors.flatMap(bgr)
            for (color, length) in stretches(pixels) {
                let number = UInt8(colors.firstIndex(of: color) ?? 0)
                bytes += length == 1 ? [number] : [number | 128] + runLength(length)
            }
            return bytes
        }
    }
}

/// A part of the picture, packed: its tiles of 64 by 64 pixels, row after row, through the server's stream.
private func packedPart(_ area: RemoteScreen.Area, _ way: Way, _ packer: Packer, picture: ((Int, Int) -> UInt32)? = nil) -> [UInt8] {
    let picture = picture ?? way.picture
    var tiles: [UInt8] = []
    for top in stride(from: 0, to: area.height, by: 64) {
        for left in stride(from: 0, to: area.width, by: 64) {
            let (wide, high) = (min(64, area.width - left), min(64, area.height - top))
            var pixels: [UInt32] = []
            for y in top..<(top + high) {
                for x in left..<(left + wide) { pixels.append(picture(x, y)) }
            }
            tiles += way.tile(pixels, wide: wide)
        }
    }
    let packed = packer.pack(tiles)
    return part(area.x, area.y, area.width, area.height, 16, u32(UInt32(packed.count)) + packed)
}

@Suite struct RemoteScreenTests {
    // MARK: Hello

    @Test func aScreenIsGreetedAndAskedForItsPicture() throws {
        var screen = RemoteScreen()
        #expect(!screen.isOpen)
        let events = try screen.take(Data(hello(4, 3)))
        #expect(events == [.ready])
        #expect(screen.isOpen)
        #expect(screen.width == 4)
        #expect(screen.height == 3)
        #expect(screen.name == "screen")
        #expect(screen.pixels == (0..<12).flatMap { _ in [UInt8(0), 0, 0, 255] })
        let wishes: [Int32] = [16, 1, 0, -239, -223, -224, Int32(bitPattern: 0xC0A1_E5CE)]
        var expected = Array("RFB 003.008\n".utf8) + [1, 1]
        expected += [0, 0, 0, 0, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]
        expected += [2, 0] + u16(wishes.count) + wishes.flatMap(s32)
        expected += asked(4, 3, all: true)
        #expect(Array(screen.drain()) == expected)
        #expect(screen.drain().isEmpty)
    }

    @Test func onlyWhatIsWantedIsAskedFor() throws {
        var screen = RemoteScreen(options: .init(compresses: false, ownsCursor: false, sharesClipboard: false))
        _ = try screen.take(Data(hello(4, 3)))
        let sent = Array(screen.drain())
        let wishes: [Int32] = [1, 0, -223, -224]
        let expected: [UInt8] = [2, 0] + u16(wishes.count) + wishes.flatMap(s32)
        #expect(Array(sent[34..<54]) == expected)
    }

    @Test func olderScreensAreSpokenToInTheirWay() throws {
        // Version 3.3 decides by itself that there is no password, and says nothing more about it.
        var old = RemoteScreen()
        let first = try old.take(Data(Array("RFB 003.003\n".utf8) + u32(1) + beginning(2, 2)))
        #expect(first == [.ready])
        let oldAnswer: [UInt8] = Array("RFB 003.003\n".utf8) + [1]
        #expect(Array(old.drain().prefix(13)) == oldAnswer)

        // Version 3.7 lets the client choose, and says nothing more either.
        var older = RemoteScreen()
        let second = try older.take(Data(Array("RFB 003.007\n".utf8) + [2, 2, 1] + beginning(2, 2)))
        #expect(second == [.ready])
        let olderAnswer: [UInt8] = Array("RFB 003.007\n".utf8) + [1, 1]
        #expect(Array(older.drain().prefix(14)) == olderAnswer)

        for version in ["RFB 003.889\n", "RFB 004.001\n"] {
            var newer = RemoteScreen()
            _ = try newer.take(Data(Array(version.utf8)))
            #expect(Array(newer.drain()) == Array("RFB 003.008\n".utf8))
        }
    }

    @Test func aPasswordOrANoEndsIt() throws {
        var locked = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.wantsPassword) {
            try locked.take(Data(Array("RFB 003.008\n".utf8) + [1, 2]))
        }
        // Once something was wrong, nothing more is taken.
        #expect(throws: RemoteScreen.Problem.wantsPassword) { try locked.take(Data([0])) }
        #expect(!locked.isOpen)

        var full = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.refused("full")) {
            try full.take(Data(Array("RFB 003.008\n".utf8) + [0] + u32(4) + Array("full".utf8)))
        }

        var refused = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.refused("no")) {
            try refused.take(Data(Array("RFB 003.008\n".utf8) + [1, 1] + u32(1) + u32(2) + Array("no".utf8)))
        }

        var oldLocked = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.wantsPassword) {
            try oldLocked.take(Data(Array("RFB 003.003\n".utf8) + u32(2)))
        }

        var oldRefused = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.refused("no")) {
            try oldRefused.take(Data(Array("RFB 003.003\n".utf8) + u32(0) + u32(2) + Array("no".utf8)))
        }
    }

    @Test(arguments: ["HTTP/1.1 400 ", "RFB 003.002\n", "RFB 003x008\n", "RFB abc.def\n"])
    func whatIsNoScreenIsToldApart(line: String) throws {
        var screen = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.notAScreen) { try screen.take(Data(line.utf8)) }
    }

    // MARK: The picture

    @Test func plainPixelsArePainted() throws {
        var screen = try opened(4, 3)
        let colors: [UInt32] = [0xFF0000, 0x00FF00, 0x0000FF, 0x123456]
        let events = try screen.take(Data(update([part(1, 1, 2, 2, 0, plain(colors))])))
        #expect(events == [.changed(RemoteScreen.Area(x: 1, y: 1, width: 2, height: 2))])
        #expect(pixel(screen, 1, 1) == [0, 0, 255, 255])
        #expect(pixel(screen, 2, 1) == [0, 255, 0, 255])
        #expect(pixel(screen, 1, 2) == [255, 0, 0, 255])
        #expect(pixel(screen, 2, 2) == [0x56, 0x34, 0x12, 255])
        #expect(shows(screen, RemoteScreen.Area(x: 1, y: 1, width: 2, height: 2)) { x, y in colors[y * 2 + x] })
        // What is different from now on is asked for at once.
        #expect(Array(screen.drain()) == asked(4, 3))
    }

    @Test func anUpdateTellsAllThatChangedAtOnce() throws {
        var screen = try opened(8, 8)
        let parts = [part(0, 0, 1, 1, 0, plain([0xFFFFFF])), part(6, 5, 2, 3, 0, plain(Array(repeating: 0x010101, count: 6)))]
        let events = try screen.take(Data(update(parts)))
        #expect(events == [.changed(RemoteScreen.Area(x: 0, y: 0, width: 8, height: 8))])

        // An update of nothing changes nothing, and the next one is still asked for.
        let none = try screen.take(Data(update([])))
        #expect(none.isEmpty)
        #expect(screen.drain().count == 20)
    }

    @Test func aPartThatMovedIsCopied() throws {
        // To the right, over itself.
        var wide = try opened(8, 1)
        let row: [UInt32] = [1, 2, 3, 4, 5, 6, 7, 8]
        _ = try wide.take(Data(update([part(0, 0, 8, 1, 0, plain(row))])))
        let moved = try wide.take(Data(update([part(2, 0, 6, 1, 1, u16(0) + u16(0))])))
        #expect(moved == [.changed(RemoteScreen.Area(x: 2, y: 0, width: 6, height: 1))])
        #expect(shows(wide, RemoteScreen.Area(x: 0, y: 0, width: 8, height: 1)) { x, _ in [1, 2, 1, 2, 3, 4, 5, 6][x] })

        // Down over itself, and back up.
        var high = try opened(1, 6)
        _ = try high.take(Data(update([part(0, 0, 1, 6, 0, plain([1, 2, 3, 4, 5, 6]))])))
        _ = try high.take(Data(update([part(0, 2, 1, 4, 1, u16(0) + u16(0))])))
        #expect(shows(high, RemoteScreen.Area(x: 0, y: 0, width: 1, height: 6)) { _, y in [1, 2, 1, 2, 3, 4][y] })
        _ = try high.take(Data(update([part(0, 0, 1, 4, 1, u16(0) + u16(2))])))
        #expect(shows(high, RemoteScreen.Area(x: 0, y: 0, width: 1, height: 6)) { _, y in [1, 2, 3, 4, 3, 4][y] })
    }

    @Test(arguments: Way.allCases)
    private func packedTilesArePainted(way: Way) throws {
        // Four tiles: a whole one, a narrow one, a low one, and a small one.
        var screen = try opened(80, 70)
        let area = RemoteScreen.Area(x: 3, y: 2, width: 70, height: 66)
        let events = try screen.take(Data(update([packedPart(area, way, Packer())])))
        #expect(events == [.changed(area)])
        #expect(shows(screen, area, way.picture))
    }

    @Test func everySmallTileMayListAllItsColorsAgain() throws {
        // As TigerVNC writes it: the colors of the whole part are listed in each tile, also in one of two pixels.
        var screen = try opened(80, 4)
        let area = RemoteScreen.Area(x: 1, y: 1, width: 65, height: 2)
        let events = try screen.take(Data(update([packedPart(area, .manyRuns, Packer())])))
        #expect(events == [.changed(area)])
        #expect(shows(screen, area, Way.manyRuns.picture))
    }

    @Test func packedPartsComeThroughOneStream() throws {
        let packer = Packer()
        var screen = try opened(80, 70)
        let (first, second) = (RemoteScreen.Area(x: 0, y: 0, width: 70, height: 20), RemoteScreen.Area(x: 5, y: 30, width: 70, height: 20))
        // Two parts in one update, each closed by itself, and then a third in an update of its own.
        _ = try screen.take(Data(update([packedPart(first, .fewRuns, packer), packedPart(second, .sixteen, packer)])))
        let third = packedPart(first, .raw, packer)
        let events = try screen.take(Data(update([third])))
        #expect(events == [.changed(first)])
        for y in 0..<20 {
            for x in 0..<70 {
                let (above, below): ([UInt8], [UInt8]) = (bgr(Way.raw.picture(x, y)) + [255], bgr(Way.sixteen.picture(x, y)) + [255])
                #expect(pixel(screen, x, y) == above)
                #expect(pixel(screen, x + 5, y + 30) == below)
            }
        }

        // The third alone means nothing: it builds on what the stream said before.
        var late = try opened(80, 70)
        #expect(throws: RemoteScreen.Problem.self) { try late.take(Data(update([third]))) }
    }

    @Test func aCopyOfAScreenGoesItsOwnWay() throws {
        let packer = Packer()
        var screen = try opened(80, 70)
        let area = RemoteScreen.Area(x: 0, y: 0, width: 70, height: 20)
        _ = try screen.take(Data(update([packedPart(area, .fewRuns, packer)])))
        // Both read the same next part, each from where the stream was when they parted.
        var other = screen
        let next = Data(update([packedPart(area, .raw, packer)]))
        _ = try screen.take(next)
        _ = try other.take(next)
        #expect(shows(screen, area, Way.raw.picture))
        #expect(other.pixels == screen.pixels)
    }

    @Test func anUpdateCanEndWithItsLastPart() throws {
        var screen = try opened(4, 3)
        let parts = [part(0, 0, 1, 1, 0, plain([0xFFFFFF])), part(0, 0, 0, 0, -224)]
        let events = try screen.take(Data(update(parts, count: 0xFFFF) + [2]))
        #expect(events == [.changed(RemoteScreen.Area(x: 0, y: 0, width: 1, height: 1)), .bell])
    }

    @Test func thePointerComesWithItsShape() throws {
        var screen = try opened(4, 3)
        #expect(screen.cursor == nil)
        // Three by two pixels. The bits say which are there: the outer two above, the middle one below.
        let colors: [UInt32] = [0xFF0000, 0x00FF00, 0x0000FF, 0x111111, 0x222222, 0x333333]
        let events = try screen.take(Data(update([part(1, 0, 3, 2, -239, plain(colors) + [0b1010_0000, 0b0100_0000])])))
        #expect(events == [.cursor])
        let cursor = try #require(screen.cursor)
        #expect(cursor.width == 3)
        #expect(cursor.height == 2)
        #expect(cursor.hotX == 1)
        #expect(cursor.hotY == 0)
        #expect(cursor.pixels == [0, 0, 255, 255, 0, 0, 0, 0, 255, 0, 0, 255, 0, 0, 0, 0, 0x22, 0x22, 0x22, 255, 0, 0, 0, 0])

        // A pointer of no size is one that isn't shown.
        _ = try screen.take(Data(update([part(0, 0, 0, 0, -239)])))
        #expect(screen.cursor == RemoteScreen.Cursor(width: 0, height: 0, hotX: 0, hotY: 0, pixels: []))
    }

    @Test func anotherSizeStartsThePictureAnew() throws {
        var screen = try opened(4, 3)
        _ = try screen.take(Data(update([part(0, 0, 1, 1, 0, plain([0xFFFFFF]))])))
        _ = screen.drain()
        let events = try screen.take(Data(update([part(0, 0, 6, 5, -223)])))
        #expect(events == [.resized])
        #expect(screen.width == 6)
        #expect(screen.height == 5)
        #expect(screen.pixels == (0..<30).flatMap { _ in [UInt8(0), 0, 0, 255] })
        // All of it is asked for, and after that again only what is different.
        #expect(Array(screen.drain()) == asked(6, 5, all: true))
        _ = try screen.take(Data(update([part(5, 4, 1, 1, 0, plain([0x0000FF]))])))
        #expect(pixel(screen, 5, 4) == [255, 0, 0, 255])
        #expect(Array(screen.drain()) == asked(6, 5))
    }

    // MARK: What is copied

    private static let caps: UInt32 = 1 << 24
    private static let asks: UInt32 = 1 << 25
    private static let peeks: UInt32 = 1 << 26
    private static let offers: UInt32 = 1 << 27
    private static let gives: UInt32 = 1 << 28

    /// What a server says about what was copied, in the newer way.
    private func clipboard(_ flags: UInt32, _ content: [UInt8] = []) -> [UInt8] {
        [3, 0, 0, 0] + s32(-Int32(content.count + 4)) + u32(flags) + content
    }

    @Test func whatIsCopiedThereIsTold() throws {
        var screen = try opened(4, 3)
        // The old way: a byte for each Latin letter.
        let old = try screen.take(Data([3, 0, 0, 0] + u32(3) + [0x61, 0xE9, 0x62]))
        #expect(old == [.copied("aéb")])

        // The newer way: the server says what it can do, and hears the same.
        let all = Self.caps | Self.asks | Self.peeks | Self.offers | Self.gives | 1
        let none = try screen.take(Data(clipboard(all, u32(20 << 20))))
        #expect(none.isEmpty)
        #expect(Array(screen.drain()) == told(all, u32(1 << 20)))

        // It says that it has text, and is asked for it.
        _ = try screen.take(Data(clipboard(Self.offers | 1)))
        #expect(Array(screen.drain()) == told(Self.asks | 1))

        // The text comes packed, with its size before it and a zero after it. Formatted text may follow.
        let text = Array("café\r\n€5".utf8) + [0]
        let packed = Packer().pack(u32(UInt32(text.count)) + text + u32(2) + [1, 2])
        let given = try screen.take(Data(clipboard(Self.gives | 1 | 2, packed)))
        #expect(given == [.copied("café\n€5")])

        // What can't be unpacked is left out, and the screen goes on.
        let broken = try screen.take(Data(clipboard(Self.gives | 1, [1, 2, 3]) + [2]))
        #expect(broken == [.bell])
    }

    @Test func aScreenThatWasNotAskedKeepsWhatIsCopiedInTheOldWay() throws {
        var screen = try opened(4, 3, .init(sharesClipboard: false))
        let events = try screen.take(Data(clipboard(Self.offers | 1) + [2]))
        #expect(events == [.bell])
        #expect(screen.drain().isEmpty)
    }

    @Test func whatIsCopiedHereIsSent() throws {
        var early = RemoteScreen()
        #expect(early.copy("a").isEmpty)

        // The old way, until the server says that it knows the newer one: other letters get lost.
        var screen = try opened(4, 3)
        #expect(Array(screen.copy("aé€")) == [6, 0, 0, 0, 0, 0, 0, 3, 0x61, 0xE9, 0x3F])
        #expect(Array(RemoteScreen.cut("ab")) == [6, 0, 0, 0, 0, 0, 0, 2, 0x61, 0x62])

        // Nothing is copied yet, and the server looks.
        _ = try screen.take(Data(clipboard(Self.caps | 1, u32(0))))
        _ = screen.drain()
        _ = try screen.take(Data(clipboard(Self.peeks)))
        #expect(Array(screen.drain()) == told(Self.offers))

        // The newer way: that there is text, and then the text, with lines as the protocol wants them.
        let sent = Array(screen.copy("café\n€5"))
        #expect(Array(sent[..<12]) == told(Self.offers | 1))
        let size = Int(Int32(bitPattern: UInt32(sent[16]) << 24 | UInt32(sent[17]) << 16 | UInt32(sent[18]) << 8 | UInt32(sent[19])).magnitude)
        #expect(Array(sent[12..<16]) == [6, 0, 0, 0])
        #expect(Array(sent[20..<24]) == u32(Self.gives | 1))
        #expect(sent.count == 20 + size)
        let text = Array("café\r\n€5".utf8) + [0]
        let whole: [UInt8] = u32(UInt32(text.count)) + text
        #expect(unpack(Array(sent[24...])) == whole)

        // The server can look and ask again, and gets the same.
        _ = try screen.take(Data(clipboard(Self.peeks)))
        #expect(Array(screen.drain()) == told(Self.offers | 1))
        _ = try screen.take(Data(clipboard(Self.asks | 1)))
        #expect(Array(screen.drain()) == Array(sent[12...]))

        // More than the server lets through isn't sent at all.
        #expect(screen.copy(String(repeating: "a", count: 3 << 20)).isEmpty)
        #expect(RemoteScreen.cut(String(repeating: "a", count: (4 << 20) + 1)).isEmpty)
    }

    @Test func tooMuchCopiedThereIsLetPass() throws {
        var screen = try opened(4, 3)
        let size = 5 << 20
        var events = try screen.take(Data([3, 0, 0, 0] + u32(UInt32(size))))
        for _ in 0..<5 { events += try screen.take(Data(count: 1 << 20)) }
        #expect(events.isEmpty)
        let after = try screen.take(Data([2]))
        #expect(after == [.bell])
    }

    // MARK: What else comes

    @Test func whatNobodyNeedsIsSkipped() throws {
        var screen = try opened(4, 3)
        // Two colors by number, then a bell.
        let events = try screen.take(Data([1, 0] + u16(0) + u16(2) + [UInt8](repeating: 9, count: 12) + [2]))
        #expect(events == [.bell])
    }

    private static let packedGarbage = u32(4) + [1, 2, 3, 4]

    /// Things that make no sense, each as an update for a screen of 4 by 3 pixels, or as another message.
    private static func nonsense() -> [(String, [UInt8])] {
        func packed(_ tiles: [UInt8]) -> [UInt8] {
            let packed = Packer().pack(tiles)
            return u32(UInt32(packed.count)) + packed
        }
        return [
            ("a part outside", update([part(3, 2, 2, 2, 0, plain([1, 2, 3, 4]))])),
            ("a copy from outside", update([part(0, 0, 2, 2, 1, u16(3) + u16(2))])),
            ("a way that nobody asked for", update([part(0, 0, 1, 1, 5, [0])])),
            ("an unknown message", [9]),
            ("packed garbage", update([part(0, 0, 2, 2, 16, packedGarbage)])),
            ("a tile that ends early", update([part(0, 0, 2, 2, 16, packed([1, 5]))])),
            ("no tile at all", update([part(0, 0, 2, 2, 16, packed([]))])),
            ("a way to pack that isn't one", update([part(0, 0, 2, 2, 16, packed([17, 0, 0, 0]))])),
            ("another one", update([part(0, 0, 2, 2, 16, packed([129, 0, 0, 0]))])),
            ("a color that isn't listed", update([part(0, 0, 2, 2, 16, packed([3, 1, 1, 1, 2, 2, 2, 3, 3, 3, 0b1100_0000, 0]))])),
            ("a run that is too long", update([part(0, 0, 2, 2, 16, packed([128, 1, 1, 1, 4]))])),
            ("a listed run that is too long", update([part(0, 0, 2, 2, 16, packed([130, 1, 1, 1, 2, 2, 2, 129, 9]))])),
            ("more packed than can be", update([part(0, 0, 2, 2, 16, u32(1 << 20))])),
            ("a huge pointer", update([part(0, 0, 4096, 1, -239)])),
            ("a huge size", update([part(0, 0, 8000, 8000, -223)])),
        ]
    }

    @Test(arguments: 0..<15)
    func whatMakesNoSenseEndsIt(number: Int) throws {
        let (name, bytes) = Self.nonsense()[number]
        var screen = try opened(4, 3)
        #expect(throws: RemoteScreen.Problem.self, "\(name)") { try screen.take(Data(bytes)) }
        #expect(throws: RemoteScreen.Problem.self, "\(name)") { try screen.take(Data([2])) }
        #expect(!screen.isOpen)
    }

    @Test func aScreenThatIsTooLargeIsNotTakenIn() throws {
        var screen = RemoteScreen()
        #expect(throws: RemoteScreen.Problem.self) {
            try screen.take(Data(Array("RFB 003.008\n".utf8) + [1, 1] + u32(0) + beginning(8000, 8000)))
        }
    }

    // MARK: In pieces

    /// Everything a server can say, one thing after the other.
    private func everything() -> [UInt8] {
        let packer = Packer()
        var said = hello(80, 70)
        said += update([part(1, 1, 2, 2, 0, plain([0xFF0000, 0x00FF00, 0x0000FF, 0x123456]))])
        said += update([packedPart(RemoteScreen.Area(x: 3, y: 2, width: 70, height: 66), .fewRuns, packer)])
        said += update([part(10, 4, 20, 20, 1, u16(3) + u16(2)), packedPart(RemoteScreen.Area(x: 0, y: 0, width: 9, height: 9), .sixteen, packer)])
        said += update([part(1, 0, 3, 2, -239, plain([1, 2, 3, 4, 5, 6]) + [0b1010_0000, 0b0100_0000])])
        said += [1, 0] + u16(0) + u16(1) + [UInt8](repeating: 9, count: 6) + [2]
        said += [3, 0, 0, 0] + u32(2) + [0x61, 0x62]
        said += clipboard(Self.caps | 1, u32(0)) + clipboard(Self.offers | 1)
        let text = Array("€".utf8) + [0]
        said += clipboard(Self.gives | 1, Packer().pack(u32(UInt32(text.count)) + text))
        said += update([part(0, 0, 1, 1, 0, plain([0xFFFFFF])), part(0, 0, 0, 0, -224)], count: 0xFFFF)
        said += update([part(0, 0, 90, 60, -223)])
        said += update([packedPart(RemoteScreen.Area(x: 20, y: 0, width: 70, height: 60), .raw, packer)])
        return said
    }

    @Test(arguments: [1, 2, 7, 1000])
    func piecesGiveTheSameAsTheWhole(size: Int) throws {
        let said = everything()
        var whole = RemoteScreen()
        let events = try whole.take(Data(said))
        let sent = whole.drain()

        var screen = RemoteScreen()
        var (pieces, answers) = ([RemoteScreen.Event](), Data())
        var place = 0
        while place < said.count {
            pieces += try screen.take(Data(said[place..<min(said.count, place + size)]))
            answers.append(screen.drain())
            place += size
        }
        #expect(pieces == events)
        #expect(answers == sent)
        #expect(screen.pixels == whole.pixels)
        #expect(screen.cursor == whole.cursor)
        #expect(screen.width == 90)
        #expect(screen.height == 60)

        let area = RemoteScreen.Area(x: 20, y: 0, width: 70, height: 60)
        #expect(events.last == .changed(area))
        #expect(events.contains(.copied("ab")))
        #expect(events.contains(.copied("€")))
        #expect(events.filter { $0 == .resized }.count == 1)
        #expect(shows(whole, area, Way.raw.picture))
    }

    @Test func whatIsBrokenAtRandomIsToldOrWaitedFor() {
        // Nothing that comes may stop the app: it is read, waited for, or thrown.
        var dice = Dice()
        let said = everything()
        var (read, thrown) = (0, 0)
        for _ in 0..<1500 {
            var bytes = said
            // The beginning is left alone mostly, so that what comes after it is read at all.
            for _ in 0...dice.below(3) { bytes[dice.below(8) == 0 ? dice.below(48) : 48 + dice.below(bytes.count - 48)] = UInt8(dice.below(256)) }
            let cut = dice.below(bytes.count)
            var screen = RemoteScreen()
            do {
                read += try screen.take(Data(bytes[..<cut])).count
                read += try screen.take(Data(bytes[cut...])).count
            } catch {
                thrown += 1
            }
            // Whatever came, the picture is as large as the screen says.
            if screen.pixels.count != screen.width * screen.height * 4 { thrown = -1_000_000 }
        }
        #expect(read > 1000)
        #expect(thrown > 100)
    }

    // MARK: What is sent

    @Test func theMouseAndTheKeysAreWrittenAsTheProtocolSays() {
        #expect(Array(RemoteScreen.pointer(x: 300, y: 5, buttons: 1)) == [5, 1, 1, 44, 0, 5])
        #expect(Array(RemoteScreen.pointer(x: -4, y: 70_000, buttons: 0)) == [5, 0, 0, 0, 255, 255])
        #expect(Array(RemoteScreen.key(0xff0d, isDown: true)) == [4, 1, 0, 0, 0, 0, 0xff, 0x0d])
        #expect(Array(RemoteScreen.key(0x0100_4E2D, isDown: false)) == [4, 0, 0, 0, 1, 0, 0x4E, 0x2D])
        let area = RemoteScreen.Area(x: 1, y: 2, width: 300, height: 4)
        #expect(Array(RemoteScreen.request(incremental: true, area)) == [3, 1, 0, 1, 0, 2, 1, 44, 0, 4])
    }

    @Test func areasAreJoined() {
        let one = RemoteScreen.Area(x: 2, y: 3, width: 4, height: 5)
        let other = RemoteScreen.Area(x: 0, y: 6, width: 3, height: 10)
        #expect(one.joined(with: other) == RemoteScreen.Area(x: 0, y: 3, width: 6, height: 13))
        #expect(one.joined(with: RemoteScreen.Area(x: 90, y: 90, width: 0, height: 4)) == one)
        #expect(RemoteScreen.Area(x: 0, y: 0, width: 0, height: 0).joined(with: other) == other)
    }

    // MARK: What it is shown from

    private func isWhole(_ picture: IOSurface, _ screen: RemoteScreen) -> Bool {
        guard picture.width == screen.width, picture.height == screen.height, picture.lock(options: .readOnly, seed: nil) == KERN_SUCCESS else { return false }
        defer { picture.unlock(options: .readOnly, seed: nil) }
        return screen.pixels.withUnsafeBytes { pixels in
            (0..<screen.height).allSatisfy { memcmp(picture.baseAddress + $0 * picture.bytesPerRow, pixels.baseAddress! + $0 * screen.width * 4, screen.width * 4) == 0 }
        }
    }

    /// Whatever changed while a picture was looked at is in it when it is handed out again.
    @Test func everyPictureIsTheScreenAsItIsNow() throws {
        var (screen, plates, dice) = (try opened(130, 70), Plates(), Dice())
        var looked: [IOSurface] = []
        for round in 0..<200 {
            let (x, y) = (dice.below(130), dice.below(70))
            let (wide, high) = (1 + dice.below(130 - x), 1 + dice.below(70 - y))
            let colors = (0..<(wide * high)).map { UInt32($0 + round * 977) & 0xFF_FFFF }
            for case .changed(let area) in try screen.take(Data(update([part(x, y, wide, high, 0, plain(colors))]))) { plates.mark(area, of: screen) }
            // Some changes come before anyone can look.
            guard dice.below(3) > 0 else { continue }
            let next = plates.next(of: screen)
            let picture = try #require(next)
            #expect(isWhole(picture, screen))
            picture.incrementUseCount()
            looked.append(picture)
            if looked.count == Plates.count { looked.remove(at: dice.below(looked.count)).decrementUseCount() }
        }
    }

    @Test func aPictureThatIsLookedAtIsLeftAlone() throws {
        var (screen, plates) = (try opened(20, 10), Plates())
        var looked: [IOSurface] = []
        for _ in 0..<Plates.count {
            let next = plates.next(of: screen)
            let picture = try #require(next)
            #expect(!looked.contains { $0 === picture })
            picture.incrementUseCount()
            looked.append(picture)
        }
        #expect(plates.next(of: screen) == nil)
        looked[2].decrementUseCount()
        #expect(plates.next(of: screen) === looked[2])

        // After another size there are new ones, which nobody looks at yet.
        for case .changed(let area) in try screen.take(Data(update([part(0, 0, 30, 15, -223), part(0, 0, 1, 1, 0, plain([0xAB_CDEF]))]))) { plates.mark(area, of: screen) }
        let next = plates.next(of: screen)
        let picture = try #require(next)
        #expect(isWhole(picture, screen) && picture.width == 30 && !looked.contains { $0 === picture })
    }

    @Test func aScreenOfNoSizeHasNoPicture() {
        var plates = Plates()
        #expect(plates.next(of: RemoteScreen()) == nil)
    }
}
