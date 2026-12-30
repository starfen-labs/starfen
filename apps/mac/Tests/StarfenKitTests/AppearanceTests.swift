import Foundation
import StarfenKit
import Testing

/// How the app looks: as it is set, as the Mac lets it be, and as it is kept.
@Suite struct AppearanceTests {
    @Test func itLooksAsUsualUntilSomethingIsSet() {
        let usual = Appearance.usual
        #expect(usual.mode == .system)
        #expect(usual.glass == 0.6 && usual.aurora == 0.85 && usual.moves)
        // The list of work is sorted by what needs the user, until that is set another way.
        #expect(Appearance.Mode.allCases.map(\.title) == ["Like the Mac", "Night", "Day"])
    }

    @Test func whatIsSetStaysBetweenNoneAndAll() {
        let look = Appearance(glass: 1.7, aurora: -3)
        #expect(look.glass == 1 && look.aurora == 0)
        #expect(Appearance(glass: .nan, aurora: .infinity) == Appearance(glass: 0, aurora: 0))
    }

    @Test func nightFollowsTheMacOnlyWhenAskedTo() {
        #expect(Appearance(mode: .system).isNight(macIsDark: true))
        #expect(!Appearance(mode: .system).isNight(macIsDark: false))
        #expect(Appearance(mode: .night).isNight(macIsDark: false))
        #expect(!Appearance(mode: .day).isNight(macIsDark: true))
    }

    @Test func aMacSetToReduceGetsSolidGlassAndAStillSky() {
        let look = Appearance(glass: 0.8)
        #expect(look.clearness(reducesTransparency: false) == 0.8)
        #expect(look.clearness(reducesTransparency: true) == 0)
        #expect(look.isMoving(reducesMotion: false))
        #expect(!look.isMoving(reducesMotion: true))
        #expect(!Appearance(moves: false).isMoving(reducesMotion: false))
        // Without an aurora there is nothing to move.
        #expect(!Appearance(aurora: 0).isMoving(reducesMotion: false))
    }

    @Test func aFileIsReadAsFarAsItMakesSense() throws {
        func read(_ text: String) throws -> Appearance {
            try JSONDecoder().decode(Appearance.self, from: Data(text.utf8))
        }
        let empty = try read("{}")
        #expect(empty == .usual)
        let whole = try read(#"{"sky":"day","glass":0.2,"aurora":0.5,"moves":false,"groupsByFolder":true}"#)
        #expect(whole == Appearance(mode: .day, glass: 0.2, aurora: 0.5, moves: false))
        // A file from before there was that switch.
        #expect(try read(#"{"sky":"day","glass":0.2,"aurora":0.5,"moves":false}"#) == Appearance(mode: .day, glass: 0.2, aurora: 0.5, moves: false))
        // A mode that this version doesn't know, a number that is too large, and a word where a number goes.
        let odd = try read(#"{"sky":"dusk","glass":7,"aurora":"much","more":1}"#)
        #expect(odd == Appearance(mode: .system, glass: 1, aurora: 0.85))
        // It was night until the user chose, and nobody can tell whether they did. So it follows the Mac.
        #expect(try read(#"{"mode":"night","glass":0.2}"#) == Appearance(mode: .system, glass: 0.2))
    }

    @Test func itIsWrittenSoThatItIsReadTheSame() throws {
        let look = Appearance(mode: .day, glass: 0.25, aurora: 1, moves: false)
        let read = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(look))
        #expect(read == look)
    }

    @Test func itIsKeptBetweenLaunches() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-look-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept(folder: folder)
        #expect(kept.appearance == .usual)
        let look = Appearance(mode: .day, glass: 0.25, aurora: 1, moves: false)
        try kept.keep(look)
        #expect(Kept(folder: folder).appearance == look)
        // A file that can't be read is as good as none.
        try Data("not what was kept".utf8).write(to: folder.appendingPathComponent("appearance.json"))
        #expect(Kept(folder: folder).appearance == .usual)
    }
}
