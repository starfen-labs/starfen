import Foundation
import Testing
import StarfenKit

@Suite struct KeysymsTests {
    @Test func lettersAndSignsKeepTheirNumbers() {
        #expect(Keysym.of("a") == 0x61)
        #expect(Keysym.of("A") == 0x41)
        #expect(Keysym.of("~") == 0x7E)
        #expect(Keysym.of(" ") == 0x20)
        #expect(Keysym.of("é") == 0xE9)
        #expect(Keysym.of("\u{A0}") == 0xA0)
    }

    @Test func otherLettersAreNamedByUnicode() {
        #expect(Keysym.of("€") == 0x0100_20AC)
        #expect(Keysym.of("\u{1F600}") == 0x0101_F600)
        #expect(Keysym.of("\u{100}") == 0x0100_0100)
    }

    @Test func whatAKeyWritesWithoutALetterIsNamedAsTheKey() {
        #expect(Keysym.of("\r") == 0xff0d)
        #expect(Keysym.of("\n") == 0xff0d)
        #expect(Keysym.of("\t") == 0xff09)
        #expect(Keysym.of("\u{8}") == 0xff08)
        // The key above Return writes this on a Mac, and deletes backwards.
        #expect(Keysym.of("\u{7F}") == 0xff08)
        #expect(Keysym.of("\u{1B}") == 0xff1b)
        #expect(Keysym.of("\u{3}") == 0xff8d)
        #expect(Keysym.of("\u{19}") == 0xfe20)
        // What AppKit writes for the arrows and their neighbors.
        #expect(Keysym.of("\u{F700}") == 0xff52)
        #expect(Keysym.of("\u{F701}") == 0xff54)
        #expect(Keysym.of("\u{F702}") == 0xff51)
        #expect(Keysym.of("\u{F703}") == 0xff53)
        #expect(Keysym.of("\u{F704}") == 0xffbe)
        #expect(Keysym.of("\u{F70F}") == 0xffc9)
        #expect(Keysym.of("\u{F728}") == 0xffff)
        #expect(Keysym.of("\u{F729}") == 0xff50)
        #expect(Keysym.of("\u{F72B}") == 0xff57)
        #expect(Keysym.of("\u{F72C}") == 0xff55)
        #expect(Keysym.of("\u{F72D}") == 0xff56)
    }

    @Test func whatNoKeyWritesHasNoName() {
        #expect(Keysym.of("\u{0}") == nil)
        #expect(Keysym.of("\u{1}") == nil)
        #expect(Keysym.of("\u{85}") == nil)
        #expect(Keysym.of("\u{F8FF}") == nil)
    }

    @Test func keysAreNamedByTheirNumber() {
        #expect(Keysym.of(key: 36) == 0xff0d)
        #expect(Keysym.of(key: 76) == 0xff8d)
        #expect(Keysym.of(key: 48) == 0xff09)
        #expect(Keysym.of(key: 49) == 0x20)
        #expect(Keysym.of(key: 51) == 0xff08)
        #expect(Keysym.of(key: 53) == 0xff1b)
        #expect(Keysym.of(key: 117) == 0xffff)
        #expect(Keysym.of(key: 123) == 0xff51)
        #expect(Keysym.of(key: 124) == 0xff53)
        #expect(Keysym.of(key: 125) == 0xff54)
        #expect(Keysym.of(key: 126) == 0xff52)
        #expect(Keysym.of(key: 115) == 0xff50)
        #expect(Keysym.of(key: 119) == 0xff57)
        #expect(Keysym.of(key: 116) == 0xff55)
        #expect(Keysym.of(key: 121) == 0xff56)
        // The top row, which isn't numbered in its order.
        let top: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        #expect(top.map { Keysym.of(key: $0) } == (0..<12).map { UInt32(0xffbe + $0) })
        // A letter's key has no name of its own: what it writes says which it is.
        #expect(Keysym.of(key: 0) == nil)
        #expect(Keysym.of(key: 63) == nil)
    }

    @Test func theKeysThatAreHeldAreNamedBySide() {
        #expect(Keysym.of(key: 56) == 0xffe1)
        #expect(Keysym.of(key: 60) == 0xffe2)
        #expect(Keysym.of(key: 59) == 0xffe3)
        #expect(Keysym.of(key: 62) == 0xffe4)
        #expect(Keysym.of(key: 58) == 0xffe9)
        #expect(Keysym.of(key: 61) == 0xffea)
        #expect(Keysym.of(key: 57) == 0xffe5)
    }

    @Test func commandIsControlThereUnlessItIsTheSystemsKey() {
        #expect(Keysym.of(key: 55) == 0xffe3)
        #expect(Keysym.of(key: 54) == 0xffe4)
        #expect(Keysym.of(key: 55, command: .system) == 0xffeb)
        #expect(Keysym.of(key: 54, command: .system) == 0xffec)
    }
}
