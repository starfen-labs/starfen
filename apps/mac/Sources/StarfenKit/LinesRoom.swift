import AppKit

/// How tall words are in a given width. They are laid out here once more, beside the field itself: to lay that out anew while
/// SwiftUI asks would have the input method asked in the middle of an update.
@MainActor public final class LinesRoom {
    private let words = NSTextStorage()
    private let lines = NSLayoutManager()
    private let room = NSTextContainer()

    public init() {
        room.lineFragmentPadding = 0
        lines.addTextContainer(room)
        words.addLayoutManager(lines)
    }

    /// The height of the words, but at least one line and at most so many.
    public func height(of text: String, in width: CGFloat, most: Int, like looks: [NSAttributedString.Key: Any]) -> CGFloat {
        let font = looks[.font] as? NSFont ?? .systemFont(ofSize: NSFont.systemFontSize)
        let line = lines.defaultLineHeight(for: font)
        words.setAttributedString(NSAttributedString(string: text, attributes: looks))
        room.size = CGSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        lines.ensureLayout(for: room)
        // A line that was only just begun has no words, and counts all the same.
        let used = max(lines.usedRect(for: room).maxY, lines.extraLineFragmentRect.maxY)
        return min(max(used, line), line * CGFloat(most)).rounded(.up)
    }
}
