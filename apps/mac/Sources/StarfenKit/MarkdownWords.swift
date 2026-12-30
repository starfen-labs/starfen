import Foundation

/// Reads the marks inside a line, by the rules of CommonMark except beside wide letters: Chinese and Japanese have
/// no spaces around words, and by the letter of the rules stars between a wide sign and a wide letter would stay.
struct Words {
    private typealias Marks = Markdown.Marks

    /// A stretch of the line. A run of stars or the like has its `sign` until it is known what it marks.
    private struct Piece {
        var text: String
        var marks: Marks = []
        var link: String?
        var sign: Unicode.Scalar?
        var count = 0
        var opens = false
        var closes = false
        var isBracket = false
    }

    private let letters: [Unicode.Scalar]
    private let isOpenEnded: Bool
    private var at = 0
    private var pieces: [Piece] = []
    private var words = String.UnicodeScalarView()
    /// The marks of the tags that are open here, such as `<b>`.
    private var tags: [(name: String, marks: Marks, link: String?)] = []

    /// Reads a paragraph. One that is `isOpenEnded` is still being written, and marks that are open at its end count.
    static func read(_ text: String, isOpenEnded: Bool = false) -> [Markdown.Span] {
        guard !text.isEmpty else { return [] }
        var words = Words(text, isOpenEnded: isOpenEnded)
        words.readAll()
        return words.spans
    }

    /// Reads what a person typed: links and code are marked in it, and every other sign is just that.
    static func typed(_ text: String) -> [Markdown.Span] {
        var words = Words(text, isOpenEnded: false)
        words.readTyped()
        return words.spans
    }

    private init(_ text: String, isOpenEnded: Bool) {
        letters = Array(text.unicodeScalars)
        self.isOpenEnded = isOpenEnded
    }

    // MARK: Reading

    private mutating func readAll() {
        while at < letters.count {
            let letter = letters[at]
            switch letter {
            case "\\": escape()
            case "`": code()
            case "*", "_", "~": sign(letter)
            case "[": bracket()
            case "!" where peek(1) == "[":
                at += 1
                bracket()
            case "]": closeBracket()
            case "<": tag()
            case "&": entity()
            case "h", "w": if !address() { take() }
            default: take()
            }
        }
        flush()
        // Half of a pair is no sign of its own yet.
        if isOpenEnded, let last = pieces.last, last.sign != nil, last.count == 1 { pieces.removeLast() }
        emphasize(from: 0)
        if isOpenEnded { goOnToTheEnd() }
    }

    private mutating func readTyped() {
        while at < letters.count {
            switch letters[at] {
            case "`": code()
            case "h", "w": if !address() { take() }
            default: take()
            }
        }
        flush()
    }

    private func peek(_ ahead: Int) -> Unicode.Scalar? { letters.indices.contains(at + ahead) ? letters[at + ahead] : nil }

    private mutating func take() {
        words.append(letters[at])
        at += 1
    }

    /// Ends the plain words before something else begins.
    private mutating func flush() {
        guard !words.isEmpty else { return }
        add(Piece(text: String(words)))
        words = String.UnicodeScalarView()
    }

    private mutating func add(_ piece: Piece) {
        var piece = piece
        for tag in tags {
            piece.marks.formUnion(tag.marks)
            piece.link = piece.link ?? tag.link
        }
        pieces.append(piece)
    }

    private mutating func escape() {
        at += 1
        guard let next = peek(0) else { return words.append("\\") }
        if !next.isASCIISign, next != "\n" { words.append("\\") }
        if next != "\n" || words.last != "\n" { words.append(next) }
        at += 1
    }

    /// Code between as many backticks on both sides.
    private mutating func code() {
        let count = run(of: "`", from: at)
        var end = at + count
        while end < letters.count {
            guard letters[end] == "`" else {
                end += 1
                continue
            }
            let closing = run(of: "`", from: end)
            if closing == count { break }
            end += closing
        }
        let isClosed = end < letters.count
        guard isClosed || isOpenEnded else {
            for _ in 0..<count { take() }
            return
        }
        flush()
        var text = String(String.UnicodeScalarView(letters[min(at + count, letters.count)..<end])).replacingOccurrences(of: "\n", with: " ")
        if !isClosed { while text.hasSuffix("`") { text.removeLast() } }
        // A space at both ends only keeps the backticks apart from the ones in it.
        if text.count > 2, text.hasPrefix(" "), text.hasSuffix(" "), !text.allSatisfy({ $0 == " " }) { text = String(text.dropFirst().dropLast()) }
        if !text.isEmpty { add(Piece(text: text, marks: .code)) }
        at = isClosed ? end + count : letters.count
    }

    private func run(of sign: Unicode.Scalar, from start: Int) -> Int {
        var end = start
        while end < letters.count, letters[end] == sign { end += 1 }
        return end - start
    }

    /// A run of stars, dashes or tildes: whether it can begin a stretch of marked words here, or end one.
    private mutating func sign(_ sign: Unicode.Scalar) {
        let count = run(of: sign, from: at)
        let before = at > 0 ? letters[at - 1] : nil
        let after = at + count < letters.count ? letters[at + count] : nil
        // One tilde alone stands for "about", or for a range.
        guard sign != "~" || count == 2 else {
            for _ in 0..<count { take() }
            return
        }
        let (spaceBefore, spaceAfter) = (before?.properties.isWhitespace ?? true, after?.properties.isWhitespace ?? true)
        let (signBefore, signAfter) = (before?.isNarrowSign ?? false, after?.isNarrowSign ?? false)
        let (wideBefore, wideAfter) = (before?.isWide ?? false, after?.isWide ?? false)
        let left = !spaceAfter && (!signAfter || spaceBefore || signBefore || wideBefore)
        let right = !spaceBefore && (!signBefore || spaceAfter || signAfter || wideAfter)
        flush()
        var piece = Piece(text: "", sign: sign, count: count)
        piece.opens = sign == "_" ? left && (!right || signBefore || wideBefore) : left
        piece.closes = sign == "_" ? right && (!left || signAfter || wideAfter) : right
        add(piece)
        at += count
    }

    // MARK: Links

    private mutating func bracket() {
        flush()
        var piece = Piece(text: "[")
        piece.isBracket = true
        add(piece)
        at += 1
    }

    /// The end of a link's words. Without an address after them, the brackets are just brackets.
    private mutating func closeBracket() {
        flush()
        guard let open = pieces.lastIndex(where: \.isBracket) else { return take() }
        pieces[open].isBracket = false
        // While it is written, its address is still to come.
        let isLast = isOpenEnded && at == letters.count - 1
        guard peek(1) == "(" || isLast, let (link, end) = destination(from: at + 2) else { return take() }
        emphasize(from: open + 1)
        for index in pieces.indices[(open + 1)...] where !pieces[index].text.isEmpty { pieces[index].link = link.isEmpty ? nil : link }
        // A picture is named by its words, or by its file if it has none.
        if open + 1 == pieces.count, !link.isEmpty { add(Piece(text: link.split(separator: "/").last.map(String.init) ?? link, link: link)) }
        pieces.remove(at: open)
        at = end
    }

    /// An address in round brackets, maybe with a title after it, and where that ends.
    private func destination(from start: Int) -> (String, Int)? {
        var (end, depth) = (start, 0)
        var link = String.UnicodeScalarView()
        let isAngled = end < letters.count && letters[end] == "<"
        if isAngled { end += 1 }
        var hasEnded = false
        while end < letters.count {
            let letter = letters[end]
            if letter == "\n" { return nil }
            if isAngled, letter == ">" {
                (hasEnded, end) = (true, end + 1)
                continue
            }
            if letter == "(" { depth += 1 }
            if letter == ")" {
                if depth == 0 { return (String(link), end + 1) }
                depth -= 1
            }
            // After a space comes only a title.
            if letter == " ", !isAngled { hasEnded = true }
            if !hasEnded { link.append(letter) }
            end += 1
        }
        // The rest of an address that is being written isn't words.
        return isOpenEnded ? ("", letters.count) : nil
    }

    /// An address that stands in the words as it is.
    private mutating func address() -> Bool {
        let starts = ["https://", "http://", "www."]
        if at > 0, letters[at - 1].properties.isAlphabetic, letters[at - 1].isASCII { return false }
        guard let start = starts.first(where: { begins(with: $0) }) else { return false }
        var end = at
        // The words of a link can be an address themselves.
        let isInside = pieces.contains(where: \.isBracket)
        while end < letters.count, !(isInside && letters[end] == "]" && end + 1 < letters.count && letters[end + 1] == "("), !letters[end].properties.isWhitespace, !letters[end].isWide, !"<>\"`|".unicodeScalars.contains(letters[end]) { end += 1 }
        // What ends the sentence isn't part of it, nor is a bracket that was opened before it.
        while end > at {
            let last = letters[end - 1]
            if ".,:;!?'*_~".unicodeScalars.contains(last) { end -= 1; continue }
            let inside = letters[at..<end]
            if last == ")", inside.count(where: { $0 == ")" }) > inside.count(where: { $0 == "(" }) { end -= 1; continue }
            if last == "]", inside.count(where: { $0 == "]" }) > inside.count(where: { $0 == "[" }) { end -= 1; continue }
            break
        }
        guard end - at > start.count else { return false }
        flush()
        let text = String(String.UnicodeScalarView(letters[at..<end]))
        add(Piece(text: text, link: start == "www." ? "https://\(text)" : text))
        at = end
        return true
    }

    private func begins(with words: String) -> Bool {
        var index = at
        for letter in words.unicodeScalars {
            guard index < letters.count, letters[index] == letter else { return false }
            index += 1
        }
        return true
    }

    // MARK: Tags and signs of HTML

    /// The few tags that agents write between words. What only looks like one, such as `List<T>`, is left as it is.
    private mutating func tag() {
        guard let end = letters[at...].prefix(300).firstIndex(of: ">") else { return take() }
        let inside = String(String.UnicodeScalarView(letters[(at + 1)..<end]))
        if inside.hasPrefix("http://") || inside.hasPrefix("https://"), !inside.contains(" ") {
            flush()
            add(Piece(text: inside, link: inside))
            at = end + 1
            return
        }
        let isEnd = inside.hasPrefix("/")
        let name = inside.drop { $0 == "/" }.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }.lowercased()
        let marks: Marks
        switch name {
        case "br", "p", "div", "details", "center", "hr", "ul", "li":
            // Each of them begins a line, unless the words are at the beginning of one.
            flush()
            if let last = pieces.last, !last.text.hasSuffix("\n") { add(Piece(text: "\n")) }
            at = end + 1
            return
        case "b", "strong", "summary", "th": marks = .strong
        case "i", "em", "cite": marks = .emphasis
        case "s", "del", "strike": marks = .struck
        case "code", "tt", "samp", "var": marks = .code
        case "kbd": marks = .key
        case "u", "sub", "sup", "span", "mark", "small", "font", "a", "ins", "abbr", "img": marks = []
        default: return take()
        }
        let says = inside.contains("=")
        let link = says ? inside.firstMatch(of: /(?:href|src)\s*=\s*["']([^"']+)["']/).map { String($0.1) } : nil
        flush()
        if isEnd {
            if let open = tags.lastIndex(where: { $0.name == name }) { tags.remove(at: open) }
        } else if name == "img" {
            let words = says ? inside.firstMatch(of: /alt\s*=\s*["']([^"']+)["']/).map { String($0.1) } ?? link ?? "" : ""
            if !words.isEmpty { add(Piece(text: words, link: link)) }
        } else if !inside.hasSuffix("/") {
            tags.append((name, marks, link))
        }
        at = end + 1
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "mdash": "—", "ndash": "–", "hellip": "…",
        "rarr": "→", "larr": "←", "uarr": "↑", "darr": "↓", "times": "×", "middot": "·", "bull": "•", "copy": "©", "deg": "°", "check": "✓",
    ]

    private mutating func entity() {
        guard let end = letters[at...].prefix(12).firstIndex(of: ";") else { return take() }
        let name = String(String.UnicodeScalarView(letters[(at + 1)..<end]))
        var text = Self.entities[name]
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            text = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        } else if name.hasPrefix("#") {
            text = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        guard let text else { return take() }
        words.append(contentsOf: text.unicodeScalars)
        at = end + 1
    }

    // MARK: Stars

    /// Finds what the runs of signs from a place on mark, as CommonMark says it.
    private mutating func emphasize(from start: Int) {
        var closer = start
        while closer < pieces.count {
            guard let sign = pieces[closer].sign, pieces[closer].closes, pieces[closer].count > 0 else {
                closer += 1
                continue
            }
            var opener = closer - 1
            while opener >= start {
                let open = pieces[opener]
                if open.sign == sign, open.opens, open.count > 0 {
                    // Two runs that could both be either don't match when they add up to three.
                    let isOdd = (open.closes || pieces[closer].opens) && (open.count + pieces[closer].count) % 3 == 0
                        && !(open.count % 3 == 0 && pieces[closer].count % 3 == 0)
                    if !isOdd { break }
                }
                opener -= 1
            }
            guard opener >= start else {
                closer += 1
                continue
            }
            let taken = min(pieces[opener].count, pieces[closer].count) >= 2 ? 2 : 1
            let marks: Marks = sign == "~" ? .struck : taken == 2 ? .strong : .emphasis
            for index in (opener + 1)..<closer {
                pieces[index].marks.formUnion(marks)
                // What was left open between the two marks nothing any more.
                pieces[index].opens = false
            }
            pieces[opener].count -= taken
            pieces[closer].count -= taken
            if pieces[closer].count == 0 { closer += 1 }
        }
    }

    /// What is open at the end of a text that is still being written goes on to that end, and no sign of it shows.
    private mutating func goOnToTheEnd() {
        // The words that it will mark, or an end that marks nothing: they aren't there yet.
        if let last = pieces.last, last.sign != nil, last.count > 0 { pieces.removeLast() }
        for index in pieces.indices {
            let piece = pieces[index]
            let before = pieces[..<index].last { !$0.text.isEmpty }?.text.unicodeScalars.last
            let beginsWord = before.map { $0.properties.isWhitespace || $0.isWide || $0.isNarrowSign } ?? true
            // The words of a link that has no end yet are shown without its bracket.
            if piece.isBracket, beginsWord { pieces[index].text = "" }
            guard let sign = piece.sign, piece.opens, (1...3).contains(piece.count), piece.count > 1 || beginsWord else { continue }
            let marks: Marks = sign == "~" ? .struck : piece.count == 1 ? .emphasis : piece.count == 2 ? .strong : [.strong, .emphasis]
            for later in pieces.indices[(index + 1)...] { pieces[later].marks.formUnion(marks) }
            pieces[index].count = 0
        }
    }

    // MARK: What came of it

    private var spans: [Markdown.Span] {
        var spans: [Markdown.Span] = []
        for piece in pieces {
            // A run that marks nothing is shown as it was written.
            let text = piece.sign.map { String(repeating: Character($0), count: piece.count) } ?? piece.text
            guard !text.isEmpty else { continue }
            if let last = spans.last, last.marks == piece.marks, last.link == piece.link {
                spans[spans.count - 1].text += text
            } else {
                spans.append(Markdown.Span(text, piece.marks, link: piece.link))
            }
        }
        // No line begins or ends with nothing.
        while let first = spans.first, first.text.allSatisfy(\.isNewline) { spans.removeFirst() }
        while let last = spans.last, last.text.allSatisfy(\.isWhitespace) { spans.removeLast() }
        while let last = spans.last, last.text.last?.isWhitespace == true { spans[spans.count - 1].text.removeLast() }
        return spans
    }
}

extension Unicode.Scalar {
    /// Whether it is as wide as it is high: Chinese, Japanese and Korean letters, and their signs.
    public var isWide: Bool {
        switch value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA960...0xA97F,
             0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD: true
        default: false
        }
    }

    /// Whether it is one of the signs on a keyboard, which a backslash takes the meaning from.
    fileprivate var isASCIISign: Bool {
        switch value {
        case 0x21...0x2F, 0x3A...0x40, 0x5B...0x60, 0x7B...0x7E: true
        default: false
        }
    }

    /// Whether it is a sign, and not one of those that go with wide letters.
    fileprivate var isNarrowSign: Bool {
        if isASCII { return isASCIISign }
        guard !isWide else { return false }
        switch properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol: return true
        default: return false
        }
    }
}
