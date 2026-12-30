import Testing
@testable import StarfenKit

@Suite("The wall of devices")
struct DeviceWallTests {
    private let area = DeviceWall.Area(left: 24, right: 1016, top: 104, bottom: 734, middle: 394)
    private let here = DeviceWall.Member(id: "mac", kind: .here, words: 80)

    private func member(_ id: String, _ kind: DeviceWall.Kind, by leader: String? = nil) -> DeviceWall.Member {
        DeviceWall.Member(id: id, kind: kind, leader: leader, words: 90)
    }

    /// The room that a window takes on its line, with what is written under it.
    private func room(_ pane: DeviceWall.Pane) -> ClosedRange<Double> {
        let half = max(pane.wide, pane.footWide, pane.words) / 2
        return (pane.x - half)...(pane.x + half)
    }

    private func four() -> [DeviceWall.Member] {
        [member("phone", .phone), member("studio", .mac), member("tablet", .tablet, by: "studio"), member("backup", .script)]
    }

    @Test("This computer is in the middle, and nobody stands on another one")
    func middle() throws {
        var wall = DeviceWall()
        wall.lay(four(), here: here, in: area)
        let mine = try #require(wall.pane("mac"))
        #expect(abs(mine.x - (area.left + area.right) / 2) < 0.5)
        #expect(wall.scale == 1)
        #expect(wall.panes.count == 5)
        // One line: all stand on the same height, and the large one is this computer's.
        #expect(Set(wall.panes.map { ($0.base * 10).rounded() }).count == 1)
        #expect(wall.panes.allSatisfy { $0.wide <= mine.wide })
        for one in wall.panes {
            #expect(room(one).lowerBound >= area.left - 0.5 && room(one).upperBound <= area.right + 0.5)
            #expect(one.top >= area.top - 0.5)
            for other in wall.panes where other.id != one.id { #expect(!room(one).overlaps(room(other))) }
        }
    }

    @Test("Who came in through another one stands next to it, and shares an opening with it")
    func kin() throws {
        var wall = DeviceWall()
        wall.lay(four(), here: here, in: area)
        let lead = try #require(wall.pane("studio")), child = try #require(wall.pane("tablet"))
        #expect(child.isKin && !lead.isKin)
        let between = wall.panes.filter { min(lead.x, child.x) < $0.x && $0.x < max(lead.x, child.x) }
        #expect(between.isEmpty)
        let way = try #require(wall.ways.first)
        #expect(wall.ways.count == 1 && way.from == "studio" && way.to == "tablet")
        #expect(way.left < way.right)
        // The opening is as high as both panes are, where it meets them.
        #expect(way.y - way.half > max(lead.top, child.top) && way.y + way.half < min(lead.bottom, child.bottom))
    }

    @Test("Nobody changes sides when another one comes or goes")
    func sides() throws {
        var wall = DeviceWall()
        wall.lay([member("phone", .phone), member("backup", .script)], here: here, in: area)
        let middle = (area.left + area.right) / 2
        let phoneIsLeft = try #require(wall.pane("phone")).x < middle, backupIsLeft = try #require(wall.pane("backup")).x < middle
        #expect(phoneIsLeft != backupIsLeft)
        wall.lay([member("phone", .phone), member("backup", .script), member("studio", .mac)], here: here, in: area)
        #expect((try #require(wall.pane("phone")).x < middle) == phoneIsLeft)
        #expect((try #require(wall.pane("backup")).x < middle) == backupIsLeft)
        wall.lay([member("backup", .script), member("studio", .mac)], here: here, in: area)
        #expect((try #require(wall.pane("backup")).x < middle) == backupIsLeft)
        #expect(wall.pane("phone") == nil)
        // Shown alone for a while, as beside the card of a new device, and then with the others again.
        wall.lay([], here: here, in: area)
        wall.lay([member("backup", .script), member("studio", .mac)], here: here, in: area)
        #expect((try #require(wall.pane("backup")).x < middle) == backupIsLeft)
    }

    @Test("Many of them stand in rows, smaller, and all on the page")
    func many() throws {
        var wall = DeviceWall()
        let kinds: [DeviceWall.Kind] = [.phone, .mac, .tablet, .script]
        let all = (0..<12).map { member("device \($0)", kinds[$0 % 4]) }
        wall.lay(all, here: here, in: area)
        #expect(wall.isMany)
        #expect(wall.scale <= 0.78)
        #expect(wall.panes.count == 13)
        #expect(Set(wall.panes.map { ($0.base * 10).rounded() }).count == 3)
        for one in wall.panes {
            #expect(room(one).lowerBound >= area.left - 1 && room(one).upperBound <= area.right + 1)
            #expect(one.top >= area.top - 1 && one.base <= area.bottom)
            for other in wall.panes where other.id != one.id && abs(other.base - one.base) < 1 { #expect(!room(one).overlaps(room(other))) }
        }
        // This computer is in the row of the middle, with one family at each side.
        let mine = try #require(wall.pane("mac"))
        #expect(wall.panes.filter { abs($0.base - mine.base) < 1 }.count == 3)
    }

    @Test("Alone, this computer is large, and the outline of the next window stands beside it")
    func alone() throws {
        var wall = DeviceWall()
        wall.lay([], here: here, slot: DeviceWall.Member(id: DeviceWall.slot, kind: .slot, words: 86), in: area)
        #expect(wall.scale == 1.34)
        #expect(wall.panes.map(\.id) == ["mac", DeviceWall.slot] || wall.panes.map(\.id) == [DeviceWall.slot, "mac"])
        #expect(abs(try #require(wall.pane("mac")).x - (area.left + area.right) / 2) < 0.5)
        #expect(wall.ways.isEmpty)
    }

    @Test("Where there is little room, they get smaller until they fit")
    func narrow() throws {
        var wall = DeviceWall(), tight = area
        tight.right = 400
        wall.lay([member("phone", .phone)], here: here, slot: DeviceWall.Member(id: DeviceWall.slot, kind: .slot, words: 86), in: tight)
        #expect(wall.scale < 1.16)
        let low = try #require(wall.panes.map { room($0).lowerBound }.min()), high = try #require(wall.panes.map { room($0).upperBound }.max())
        #expect(high - low <= tight.right - tight.left + 12)
    }

    @Test("A point on a window finds it, also on the foot of a computer, and a point beside it finds nothing")
    func hit() throws {
        var wall = DeviceWall()
        wall.lay(four(), here: here, in: area)
        let phone = try #require(wall.pane("phone")), mine = try #require(wall.pane("mac"))
        #expect(wall.hit(x: phone.x, y: phone.y) == "phone")
        #expect(wall.hit(x: mine.x - mine.footWide / 2 + 3, y: mine.footY) == "mac")
        #expect(wall.hit(x: phone.x, y: phone.top - 30) == nil)
        #expect(wall.hit(x: area.left - 20, y: area.top - 60) == nil)
    }
}

@Suite("The sky behind the wall")
struct WallSkyTests {
    @Test("It is the same every time, by day and by night, and never darker than nothing")
    func same() {
        for isNight in [false, true] {
            for (x, y) in [(0.1, 0.05), (0.9, 0.4), (1.7, 0.62), (2.1, 0.97)] {
                let one = WallSky.color(x: x, y: y, isNight: isNight), other = WallSky.color(x: x, y: y, isNight: isNight)
                #expect(one == other)
                #expect(min(one.red, one.green, one.blue) >= 0 && max(one.red, one.green, one.blue) < 1.6)
            }
        }
    }

    @Test("By day it is light, and by night dark with light in it")
    func dayAndNight() {
        var day = 0.0, night = 0.0, brightest = 0.0
        for row in 0..<20 {
            for column in 0..<44 {
                let x = (Double(column) + 0.5) / 20, y = (Double(row) + 0.5) / 20
                let light = WallSky.color(x: x, y: y, isNight: false), dark = WallSky.color(x: x, y: y, isNight: true)
                day += (light.red + light.green + light.blue) / 3
                night += (dark.red + dark.green + dark.blue) / 3
                brightest = max(brightest, dark.red, dark.green, dark.blue)
            }
        }
        #expect(day / 880 > 0.6)
        #expect(night / 880 < 0.4)
        #expect(brightest > 0.3)
    }

    @Test("Its picture has four bytes for each point, with the colors of those places")
    func picture() {
        let bytes = WallSky.picture(wide: 22, high: 10, isNight: false)
        #expect(bytes.count == 22 * 10 * 4)
        let color = WallSky.color(x: 7.5 / 10, y: 3.5 / 10, isNight: false), at = (3 * 22 + 7) * 4
        #expect(bytes[at] == UInt8(max(0, min(255, color.red * 255))))
        #expect(bytes[at + 1] == UInt8(max(0, min(255, color.green * 255))))
        #expect(bytes[at + 2] == UInt8(max(0, min(255, color.blue * 255))))
        #expect(bytes[at + 3] == 255)
    }
}
