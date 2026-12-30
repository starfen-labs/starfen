import AppKit
import StarfenKit
import SwiftUI

/// How words are set: how large, under which sky, and whose they are.
nonisolated struct MarkLook: Hashable {
    enum Voice { case agent, mine, thought }

    var size: CGFloat = 14
    var sky: Sky = .night
    var voice: Voice = .agent

    /// The room between two parts, as a share of the size of the letters.
    func room(_ share: CGFloat) -> CGFloat { (size * share).rounded() }
}

/// The colors that words and code have, worked out once for each look.
final class MarkInk {
    let words, strong, quiet, faint, link, pill, box, line, bar: NSColor
    let done: NSColor
    private let code: [Code.Kind: NSColor]
    let came, went: NSColor

    private static var kept: [MarkLook: MarkInk] = [:]

    static func of(_ look: MarkLook) -> MarkInk {
        if let ink = kept[look] { return ink }
        let ink = MarkInk(look)
        kept[look] = ink
        return ink
    }

    private init(_ look: MarkLook) {
        let theme = Theme(sky: look.sky)
        let isNight = look.sky == .night
        let ink = NSColor(theme.ink)
        switch look.voice {
        case .agent:
            (words, strong) = (ink.withAlphaComponent(0.92), ink)
            (quiet, faint) = (NSColor(theme.text2), NSColor(theme.text3))
            link = NSColor(theme.text(.glacier))
            pill = ink.withAlphaComponent(isNight ? 0.12 : 0.075)
            box = isNight ? NSColor(Brand.void).withAlphaComponent(0.46) : ink.withAlphaComponent(0.05)
        case .mine:
            (words, strong, quiet, faint, link) = (.white, .white, .white.withAlphaComponent(0.85), .white.withAlphaComponent(0.7), .white)
            (pill, box) = (.white.withAlphaComponent(0.2), .black.withAlphaComponent(0.2))
        case .thought:
            let light = NSColor(theme.text(.violet))
            (words, strong, quiet, faint, link) = (light.withAlphaComponent(0.92), light, light.withAlphaComponent(0.8), light.withAlphaComponent(0.7), light)
            (pill, box) = (light.withAlphaComponent(0.14), light.withAlphaComponent(0.09))
        }
        line = ink.withAlphaComponent(isNight ? 0.13 : 0.12)
        bar = NSColor(Brand.violet).withAlphaComponent(isNight ? 0.7 : 0.55)
        done = NSColor(theme.text(.green))
        let isDark = isNight || look.voice == .mine
        let color = { (night: UInt32, day: UInt32) in NSColor(Color(hex: isDark ? night : day)) }
        // The aurora's own colors, a step softer: a page of code is no sign.
        code = [
            .keyword: color(0xB9AEFF, 0x6240D8), .name: color(0x7FE3EA, 0x00717C), .type: color(0xFFB3D9, 0xB01E6E), .text: color(0x86EBBE, 0x0B7A4E),
            .number: color(0xFFD08A, 0x99600A), .property: color(0x9FD4FF, 0x1C64B0), .variable: color(0xFFB59A, 0xB4471C), .tag: color(0xFF9DA6, 0xBC2A3C),
            .place: color(0xB9AEFF, 0x6240D8), .note: strong.withAlphaComponent(isDark ? 0.5 : 0.52), .sign: strong.withAlphaComponent(isDark ? 0.62 : 0.6),
            .output: strong.withAlphaComponent(0.66), .added: color(0x86EBBE, 0x0B7A4E), .removed: color(0xFF9DA6, 0xBC2A3C),
        ]
        came = NSColor(Brand.green).withAlphaComponent(isDark ? 0.13 : 0.17)
        went = NSColor(Brand.flare).withAlphaComponent(isDark ? 0.17 : 0.15)
    }

    func color(_ kind: Code.Kind) -> NSColor { code[kind] ?? strong }
}

nonisolated extension NSAttributedString.Key {
    /// A round ground behind a few words, such as a piece of code: its color.
    static let markPill = NSAttributedString.Key("starfen.pill")
    /// A ground behind the whole line, as a change has it: its color.
    static let markLine = NSAttributedString.Key("starfen.line")
    /// What stands for this when it is copied, such as a dash for a drawn point.
    static let markPlain = NSAttributedString.Key("starfen.plain")
    /// How far over the bottom of a line its letters stand, so that they are in the middle of it.
    static let markBelow = NSAttributedString.Key("starfen.below")
}

/// One part of a text that is set: words that belong together, or something with a place of its own.
struct MarkPart: Equatable {
    enum Kind: Equatable {
        case words(NSAttributedString)
        case code(CodeText)
        case table(MarkGrid)
        case rule
    }

    var kind: Kind
    /// How far it is set in, and how many quotes it is in.
    var inset: CGFloat = 0
    var quotes = 0
    /// The room above it, unless it is the first.
    var above: CGFloat = 0
}

/// Code as it is shown.
struct CodeText: Equatable {
    var text: NSAttributedString
    /// What it says over itself: the file it is from, or its language.
    var title = ""
}

/// Sets what was read of a text: as attributed words, and what stands between them.
struct MarkSetter {
    let look: MarkLook
    private let ink: MarkInk
    private let lineHeight: CGFloat
    private var parts: [MarkPart] = []
    /// The words that go into one part, as long as nothing else comes between them.
    private var words = NSMutableAttributedString()
    private var wordsAbove: CGFloat = 0
    private var wordsInset: CGFloat = 0
    private var quotes = 0
    /// Whether the last thing was a heading, which what is under it stays close to.
    private var isUnderHeading = false

    /// The most that is kept of what was set: going from one place to another sets nothing twice.
    private static let kept: NSCache<Key, Kept> = {
        let cache = NSCache<Key, Kept>()
        cache.countLimit = 600
        return cache
    }()

    private nonisolated final class Kept {
        let parts: [MarkPart]
        init(_ parts: [MarkPart]) { self.parts = parts }
    }

    private nonisolated final class Key: NSObject {
        let text: String
        let look: MarkLook

        init(_ text: String, _ look: MarkLook) { (self.text, self.look) = (text, look) }

        /// By how long the text is, and by both of its ends: to go through all of a long one takes longer than to look it up.
        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(text.utf8.count)
            for byte in text.utf8.prefix(32) { hasher.combine(byte) }
            for byte in text.utf8.suffix(32) { hasher.combine(byte) }
            hasher.combine(look)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return other.look == look && other.text == text
        }
    }

    /// A text, read and set.
    static func parts(of text: String, _ look: MarkLook) -> [MarkPart] {
        let key = Key(text, look)
        if let kept = kept.object(forKey: key) { return kept.parts }
        let blocks = look.voice == .mine ? Markdown.typed(text) : Markdown.blocks(of: text)
        var setter = MarkSetter(look, isWide: text.hasWideLetters)
        setter.set(blocks, inset: 0)
        setter.flush()
        kept.setObject(Kept(setter.parts), forKey: key)
        return setter.parts
    }

    fileprivate init(_ look: MarkLook, isWide: Bool) {
        self.look = look
        ink = MarkInk.of(look)
        // Wide letters fill their line from top to bottom, so there is more room between two lines of them.
        lineHeight = (look.size * (isWide ? 1.64 : 1.5)).rounded()
    }

    /// What was set, once more words come after it: this one stays as it is.
    fileprivate func with(_ blocks: [Markdown.Block]) -> [MarkPart] {
        var all = self
        all.words = NSMutableAttributedString(attributedString: words)
        all.set(blocks, inset: 0)
        all.flush()
        return all.parts
    }

    /// How much was set: the parts that are done, and the letters of the one that goes on.
    fileprivate var reach: MarkReach { MarkReach(parts: parts.count, letters: words.length) }

    // MARK: Blocks

    fileprivate mutating func set(_ blocks: [Markdown.Block], inset: CGFloat, first: CGFloat? = nil) {
        for (index, block) in blocks.enumerated() {
            // The room above the first block is that of whatever holds it.
            let above = index == 0 ? first : nil
            let close = isUnderHeading ? look.room(0.42) : nil
            isUnderHeading = false
            switch block {
            case .paragraph(let spans):
                add(line(spans, look.size), inset: inset, above: above ?? close ?? look.room(0.72))
            case .heading(let level, let spans):
                let (size, weight): (CGFloat, NSFont.Weight) = switch level {
                case 1: (look.size + 6, .bold)
                case 2: (look.size + 3.5, .bold)
                case 3: (look.size + 1.5, .semibold)
                default: (look.size, .semibold)
                }
                let title = line(spans, size, weight: weight, color: level > 4 ? ink.quiet : ink.strong)
                if level <= 2 { title.addAttribute(.kern, value: -0.2, range: NSRange(location: 0, length: title.length)) }
                add(title, inset: inset, above: above ?? look.room(level <= 2 ? 1.5 : 1.2), size: size, height: (size * 1.4).rounded())
                isUnderHeading = true
            case .list(let items, let isLoose):
                set(items, isLoose: isLoose, inset: inset, first: above ?? close ?? look.room(0.6))
            case .quote(let inside):
                flush()
                quotes += 1
                let start = parts.count
                set(inside, inset: inset + look.room(1), first: 0)
                flush()
                quotes -= 1
                if parts.indices.contains(start) { parts[start].above = above ?? close ?? look.room(0.85) }
            case .code(let language, let name, let text):
                add(.code(code(text, language: language, name: name)), inset: inset, above: above ?? close ?? look.room(0.85))
            case .table(let table):
                add(.table(MarkGrid(table, look: look, set: { line($0, $1, weight: $2, color: $3) })), inset: inset, above: above ?? close ?? look.room(0.7))
            case .rule:
                add(.rule, inset: inset, above: above ?? look.room(1.3))
            }
        }
    }

    /// Something that has a place of its own. The words before it are a part, and those after it another.
    private mutating func add(_ kind: MarkPart.Kind, inset: CGFloat, above: CGFloat) {
        flush()
        parts.append(MarkPart(kind: kind, inset: inset, quotes: quotes, above: parts.isEmpty ? 0 : above))
    }

    private mutating func flush() {
        guard words.length > 0 else { return }
        parts.append(MarkPart(kind: .words(words), inset: wordsInset, quotes: quotes, above: parts.isEmpty ? 0 : wordsAbove))
        words = NSMutableAttributedString()
    }

    /// Words that go on where the last ones ended, as a paragraph of its own.
    private mutating func add(_ text: NSMutableAttributedString, inset: CGFloat, above: CGFloat, size: CGFloat? = nil, height: CGFloat? = nil, _ change: (NSMutableParagraphStyle) -> Void = { _ in }) {
        var above = above
        // After something that isn't words, there is as much room as before it.
        if words.length == 0 {
            wordsInset = quotes > 0 ? look.room(1) * CGFloat(quotes) : 0
            if let last = parts.last, !isWords(last.kind) { above = max(above, look.room(last.kind == .rule ? 1.3 : 0.95)) }
            wordsAbove = above
            above = 0
        } else {
            words.append(NSAttributedString(string: "\n", attributes: words.attributes(at: words.length - 1, effectiveRange: nil).filter { [.font, .paragraphStyle, .markBelow].contains($0.key) }))
        }
        let style = NSMutableParagraphStyle()
        let line = height ?? lineHeight
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.paragraphSpacingBefore = above
        style.firstLineHeadIndent = inset - wordsInset
        style.headIndent = inset - wordsInset
        style.lineBreakStrategy = [.pushOut, .hangulWordPriority]
        change(style)
        text.addAttributes([.paragraphStyle: style, .markBelow: below(line, size ?? look.size)], range: NSRange(location: 0, length: text.length))
        words.append(text)
    }

    private func isWords(_ kind: MarkPart.Kind) -> Bool { if case .words = kind { true } else { false } }

    // MARK: Lists

    private mutating func set(_ items: [Markdown.Item], isLoose: Bool, inset: CGFloat, first: CGFloat) {
        // The signs stand in a column that is as wide as the longest number needs.
        let digits = items.compactMap { if case .number(let number) = $0.mark { String(number).count } else { nil } }.max()
        let hasToDo = items.contains { if case .toDo = $0.mark { true } else { false } }
        let column = digits.map { max(look.size * (0.62 * CGFloat($0) + 0.86), look.room(1.5)) } ?? look.room(hasToDo ? 1.72 : 1.36)
        for (index, item) in items.enumerated() {
            let above = index == 0 ? first : look.room(isLoose ? 0.72 : 0.32)
            let start = inset + column
            var blocks = item.blocks
            var said = NSMutableAttributedString()
            // What comes before its first words, when it begins with something else.
            if case .paragraph(let spans) = blocks.first {
                said = line(spans, look.size, color: item.mark == .toDo(isDone: true) ? ink.quiet : nil)
                blocks.removeFirst()
            }
            let line = sign(of: item.mark, depth: Int((inset / look.room(1)).rounded()))
            line.append(said)
            let column = start - wordsInsetNow
            let stops = [NSTextTab(textAlignment: .right, location: max(1, column - look.size * 0.5)), NSTextTab(textAlignment: .left, location: column)]
            add(line, inset: inset, above: above) { style in
                style.headIndent = column
                style.tabStops = stops
                style.firstLineHeadIndent = 0
            }
            set(blocks, inset: start, first: isLoose ? look.room(0.5) : look.room(0.32))
        }
    }

    /// How far the words are set in that are being gathered, or would be if they began now.
    private var wordsInsetNow: CGFloat { words.length > 0 ? wordsInset : quotes > 0 ? look.room(1) * CGFloat(quotes) : 0 }

    /// What a point begins with, between two tabs: the first ends its column, and the second begins its words.
    private func sign(of mark: Markdown.Item.Mark, depth: Int) -> NSMutableAttributedString {
        let sign = NSMutableAttributedString(string: "\t", attributes: [.font: font(look.size)])
        var plain = "- "
        switch mark {
        case .point:
            sign.append(NSAttributedString(string: depth < 2 ? "•" : "◦", attributes: [.font: font(look.size, .bold), .foregroundColor: ink.faint]))
        case .number(let number):
            plain = "\(number). "
            sign.append(NSAttributedString(string: "\(number).", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: look.size - 0.5, weight: .medium), .foregroundColor: ink.faint]))
        case .toDo(let isDone):
            plain = isDone ? "[x] " : "[ ] "
            sign.append(NSAttributedString(attachment: ToDoMark.attachment(isDone: isDone, size: look.size, color: isDone ? ink.done : ink.faint)))
        }
        sign.append(NSAttributedString(string: "\t", attributes: [.font: font(look.size)]))
        sign.addAttribute(.markPlain, value: plain, range: NSRange(location: 0, length: sign.length))
        return sign
    }

    // MARK: Words

    private func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }

    /// The words of a line with what is marked in them.
    private func line(_ spans: [Markdown.Span], _ size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor? = nil) -> NSMutableAttributedString {
        let line = NSMutableAttributedString()
        for span in spans {
            // A break inside a paragraph is a new line of it, and no new paragraph.
            let text = span.text.replacingOccurrences(of: "\n", with: "\u{2028}")
            var marks: [NSAttributedString.Key: Any] = [:]
            let isStrong = span.marks.contains(.strong)
            var font = font(size, isStrong ? max(weight, .semibold) : weight)
            marks[.foregroundColor] = color ?? (isStrong ? ink.strong : ink.words)
            if span.marks.contains(.code) || span.marks.contains(.key) {
                font = .monospacedSystemFont(ofSize: (size * 0.9 * 2).rounded() / 2, weight: isStrong ? .semibold : .medium)
                marks[.foregroundColor] = color ?? ink.strong
                marks[.markPill] = ink.pill
            } else if span.marks.contains(.emphasis) || look.voice == .thought {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            marks[.font] = font
            if span.marks.contains(.struck) {
                marks[.foregroundColor] = ink.faint
                marks[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                marks[.strikethroughColor] = ink.faint
            }
            if let link = span.link {
                marks[.link] = link
                marks[.foregroundColor] = ink.link
                marks[.underlineStyle] = NSUnderlineStyle.single.rawValue
                marks[.underlineColor] = ink.link.withAlphaComponent(0.38)
            }
            let start = line.length
            line.append(NSAttributedString(string: text, attributes: marks))
            if span.marks.contains(.emphasis) { slant(line, from: start) }
        }
        breathe(line, size)
        return line
    }

    /// Wide letters have no slanted cut of their own. Among the slanted ones they are leaned over.
    private func slant(_ line: NSMutableAttributedString, from start: Int) {
        let text = line.string as NSString
        var at = start
        while at < text.length {
            let letter = text.rangeOfComposedCharacterSequence(at: at)
            if text.substring(with: letter).unicodeScalars.first?.isWide == true { line.addAttribute(.obliqueness, value: 0.18, range: letter) }
            at = NSMaxRange(letter)
        }
    }

    /// A little air where wide letters and narrow ones meet, and around what has a ground of its own.
    private func breathe(_ line: NSMutableAttributedString, _ size: CGFloat) {
        let text = line.string as NSString
        guard text.length > 1 else { return }
        var pills: [NSRange] = []
        line.enumerateAttribute(.markPill, in: NSRange(location: 0, length: text.length)) { value, range, _ in if value != nil { pills.append(range) } }
        var before = text.character(at: 0)
        for at in 1..<text.length {
            let letter = text.character(at: at)
            if before.isWideLetter && letter.isNarrowWord || before.isNarrowWord && letter.isWideLetter {
                line.addAttribute(.kern, value: size * 0.16, range: NSRange(location: at - 1, length: 1))
            }
            before = letter
        }
        for pill in pills {
            line.addAttribute(.kern, value: 4, range: NSRange(location: NSMaxRange(pill) - 1, length: 1))
            if pill.location > 0, text.character(at: pill.location - 1) != 0x2028 { line.addAttribute(.kern, value: 4, range: NSRange(location: pill.location - 1, length: 1)) }
        }
    }

    // MARK: Code

    private func code(_ text: String, language: String, name: String) -> CodeText {
        let size = look.size - 1.5
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = (size * 1.52).rounded()
        style.maximumLineHeight = style.minimumLineHeight
        style.defaultTabInterval = NSAttributedString(string: "    ", attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular)]).size().width
        style.tabStops = []
        let set = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular), .foregroundColor: ink.strong, .paragraphStyle: style,
            .markBelow: below(style.minimumLineHeight, size),
        ])
        for token in Code.tokens(of: text, language: language) {
            set.addAttribute(.foregroundColor, value: ink.color(token.kind), range: token.range)
            if token.kind == .added || token.kind == .removed {
                set.addAttribute(.markLine, value: token.kind == .added ? ink.came : ink.went, range: token.range)
            }
        }
        // One command says by itself what it is.
        let isShort = !text.contains("\n") && Code.title(of: language) == "Shell"
        return CodeText(text: set, title: !name.isEmpty ? name : isShort ? "" : Code.title(of: language))
    }
}

/// How far a text goes: so many of its parts, and so many letters of the one after them.
struct MarkReach: Equatable {
    var parts = 0
    var letters = 0
}

/// Sets a text that is being written. What stays as it is was set already, so only its end is set again:
/// a long answer costs no more with each word than a short one.
final class MarkWriter {
    let look: MarkLook
    private var text = ""
    private var growing = Markdown.Growing()
    private var isWide = false
    /// The settled blocks of the text, as they are set.
    private var setter: MarkSetter
    private var count = 0

    init(_ look: MarkLook) {
        self.look = look
        setter = MarkSetter(look, isWide: false)
    }

    /// All of the text as it is now, and how far it is the same as the last time. Nil if nothing is different.
    func take(_ new: String) -> (parts: [MarkPart], same: MarkReach)? {
        guard new != text || text.isEmpty else { return nil }
        let goesOn = growing.take(new)
        let more = goesOn ? Substring(new.utf8.dropFirst(text.utf8.count)) : Substring(new)
        text = new
        // One wide letter gives every line more room.
        if !goesOn || !isWide && String(more).hasWideLetters {
            isWide = isWide && goesOn || new.hasWideLetters
            setter = MarkSetter(look, isWide: isWide)
            count = 0
        }
        let same = count == 0 ? MarkReach() : setter.reach
        if growing.settled.count > count {
            setter.set(Array(growing.settled[count...]), inset: 0)
            count = growing.settled.count
        }
        return (setter.with(growing.open), same)
    }
}

/// Where the letters of a line stand: their capitals are in the middle of it.
func below(_ line: CGFloat, _ size: CGFloat) -> CGFloat { ((line - NSFont.systemFont(ofSize: size).capHeight)).rounded() / 2 }

/// The round sign of something to do, open or ticked.
enum ToDoMark {
    static func attachment(isDone: Bool, size: CGFloat, color: NSColor) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: isDone ? .semibold : .regular).applying(.init(paletteColors: isDone ? [.white, color] : [color]))
        attachment.image = NSImage(systemSymbolName: isDone ? "checkmark.circle.fill" : "circle", accessibilityDescription: isDone ? "Done" : "To do")?.withSymbolConfiguration(look)
        let side = (size * 1.16).rounded()
        attachment.bounds = CGRect(x: 0, y: -(size * 0.24).rounded(), width: side, height: side)
        return attachment
    }
}

extension UInt16 {
    /// A wide letter, not one of the signs that go with them: those have room of their own.
    fileprivate var isWideLetter: Bool { (0x3040...0x30FF).contains(self) || (0x3400...0x9FFF).contains(self) || (0xAC00...0xD7AF).contains(self) || (0xD840...0xD87F).contains(self) }
    fileprivate var isNarrowWord: Bool { (0x30...0x39).contains(self) || (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self) || (0xC0...0x24F).contains(self) }
}

private func max(_ one: NSFont.Weight, _ other: NSFont.Weight) -> NSFont.Weight { one.rawValue > other.rawValue ? one : other }

extension String {
    /// Whether it is more than a few words in a row: it has paragraphs, or a list, a table or code.
    var hasParts: Bool { trimmingCharacters(in: .whitespacesAndNewlines).contains("\n") }

    /// Whether it has letters as wide as they are high, such as Chinese, Japanese or Korean ones.
    var hasWideLetters: Bool { unicodeScalars.contains(where: \.isWide) }
}
