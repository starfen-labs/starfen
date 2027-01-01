import AppKit
import Testing
@testable import StarfenKit

@Suite("The room for what is written") @MainActor struct LinesRoomTests {
    private let looks: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13.5)]
    private func height(_ text: String, most: Int = 6) -> CGFloat { LinesRoom().height(of: text, in: 200, most: most, like: looks) }

    @Test("One line when nothing is written, and as many as the words need")
    func grows() {
        let one = height("")
        #expect(one > 0 && height("Hi") == one)
        #expect(height(String(repeating: "word ", count: 20)) > one * 2)
    }

    @Test("A line that was only just begun counts")
    func begins() { #expect(height("Hi\n") == height("Hi\nthere")) }

    @Test("No more lines than asked for")
    func ends() {
        #expect(height(String(repeating: "a\n", count: 40)) == height("a\nb\nc\nd\ne\nf"))
        #expect(height(String(repeating: "a\n", count: 40), most: 1) == height(""))
    }
}
