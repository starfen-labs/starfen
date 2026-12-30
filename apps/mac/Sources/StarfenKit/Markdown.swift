import Foundation

/// What agents write, read as Markdown: as much of it as they use, and nothing that needs a web view.
public enum Markdown {
    /// Words that are marked the same way all along.
    public struct Span: Equatable, Sendable {
        public var text: String
        public var marks: Marks
        /// Where a press on them leads.
        public var link: String?

        public init(_ text: String, _ marks: Marks = [], link: String? = nil) {
            self.text = text
            self.marks = marks
            self.link = link
        }
    }

    public struct Marks: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let strong = Marks(rawValue: 1)
        public static let emphasis = Marks(rawValue: 2)
        public static let code = Marks(rawValue: 4)
        public static let struck = Marks(rawValue: 8)
        /// A key of the keyboard.
        public static let key = Marks(rawValue: 16)
    }

    /// One point of a list, with all that belongs to it: more words, a list of its own, or code.
    public struct Item: Equatable, Sendable {
        public enum Mark: Equatable, Sendable { case point, number(Int), toDo(isDone: Bool) }

        public var mark: Mark
        public var blocks: [Block]

        public init(_ mark: Mark = .point, _ blocks: [Block]) {
            self.mark = mark
            self.blocks = blocks
        }
    }

    /// The side of a table's column that its words stand at.
    public enum Side: Equatable, Sendable { case leading, center, trailing }

    public struct Table: Equatable, Sendable {
        public var head: [[Span]]
        /// Each as wide as the head.
        public var rows: [[[Span]]]
        /// One for each column.
        public var sides: [Side]

        public init(head: [[Span]], rows: [[[Span]]], sides: [Side]) {
            self.head = head
            self.rows = rows
            self.sides = sides
        }
    }

    public indirect enum Block: Equatable, Sendable {
        /// Words, with their line breaks in them.
        case paragraph([Span])
        case heading(Int, [Span])
        /// A loose list has room between its points, as one with paragraphs in them needs.
        case list([Item], isLoose: Bool)
        /// `name` is the file it is from, where that is told.
        case code(language: String, name: String, text: String)
        case quote([Block])
        case table(Table)
        case rule
    }

    /// Reads a text block by block. A code block that isn't closed yet runs to the end. Of a text that is still
    /// `beingWritten`, the marks at its end count as if they were closed already, so that none of them flashes up.
    public static func blocks(of text: String, beingWritten: Bool = false) -> [Block] {
        Blocks(isBeingWritten: beingWritten).read(lines(of: text), depth: 0)
    }

    /// A text that is being written, read as it grows. What comes can still change its last two blocks, and none
    /// before: those are read once, and only the end is read again.
    public struct Growing: Sendable {
        /// The blocks that stay as they are, and those at the end that may not.
        public private(set) var settled: [Block] = []
        public private(set) var open: [Block] = []
        /// The part of the text that the settled ones are read from.
        private var read = ""

        public init() {}

        /// Reads the text as it is now. False if it isn't the one from before with more at its end: then it is read anew.
        @discardableResult
        public mutating func take(_ text: String) -> Bool {
            let goesOn = text.utf8.starts(with: read.utf8)
            if !goesOn { self = Growing() }
            let rest = String(text[text.utf8.index(text.startIndex, offsetBy: read.utf8.count)...])
            // A return at the end of a line is taken away before it is read, and then the places in it are others.
            guard !rest.utf8.contains(0x0D) else {
                open = Markdown.blocks(of: rest, beingWritten: true)
                return goesOn
            }
            let lines = lines(of: rest)
            var begins: [Int] = []
            open = Blocks(isBeingWritten: true).read(lines, depth: 0) { begins.append($0) }
            guard open.count > 2 else { return goesOn }
            settled += open[..<(open.count - 2)]
            read += rest[..<lines[begins[open.count - 2]].raw.startIndex]
            open = Array(open.suffix(2))
            return goesOn
        }
    }

    /// Reads the marks in one line, which begins no block whatever it begins with.
    public static func words(of line: String) -> [Span] { Words.read(line) }

    /// Reads what a person typed: only its code is Markdown, since a star or a dash of theirs is just that.
    public static func typed(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var words: [String] = []
        let lines = lines(of: text)
        var index = 0
        func close() {
            let said = words.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !said.isEmpty { blocks.append(.paragraph(Words.typed(said))) }
            words = []
        }
        while index < lines.count {
            if let fence = Fence(lines[index]), lines[(index + 1)...].contains(where: fence.isClosed) {
                close()
                blocks.append(fence.block(in: lines, from: &index))
            } else {
                words.append(String(lines[index].raw))
                index += 1
            }
        }
        close()
        return blocks
    }

    private static func lines(of text: String) -> [Line] {
        // To Swift, a return and a new line are one letter. Looking for bytes is quick, where letters have to be found first.
        let text = text.utf8.contains(0x0D) ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        return text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { Line(Substring($0)) }
    }

    /// A line, and how far it is set in.
    struct Line {
        let raw: Substring
        let indent: Int
        /// From its first letter to its last.
        let text: Substring
        var isBlank: Bool { text.isEmpty }

        init(_ raw: Substring) {
            var indent = 0
            var start = raw.startIndex
            while start < raw.endIndex, raw[start] == " " || raw[start] == "\t" {
                indent += raw[start] == "\t" ? 4 - indent % 4 : 1
                start = raw.index(after: start)
            }
            var end = raw.endIndex
            while end > start, raw[raw.index(before: end)].isWhitespace { end = raw.index(before: end) }
            (self.raw, self.indent, text) = (raw, indent, raw[start..<end])
        }

        /// The same line, with up to so many columns of what it is set in by taken away.
        func outdented(_ columns: Int) -> Line {
            var (column, start) = (0, raw.startIndex)
            while column < columns, start < raw.endIndex, raw[start] == " " || raw[start] == "\t" {
                column += raw[start] == "\t" ? 4 - column % 4 : 1
                start = raw.index(after: start)
            }
            let rest = raw[start...]
            return Line(column > columns ? Substring(String(repeating: " ", count: column - columns) + rest) : rest)
        }
    }

    /// The line that opens a code block: three or more of ` or ~, and what the code is after them.
    struct Fence {
        private let mark: Character
        private let count: Int
        private let indent: Int
        private let language: String
        private let name: String

        init?(_ line: Line) {
            guard let mark = line.text.first, mark == "`" || mark == "~" else { return nil }
            let run = line.text.prefix { $0 == mark }
            let rest = line.text.dropFirst(run.count).trimmingCharacters(in: .whitespaces)
            guard run.count >= 3, !rest.contains("`") else { return nil }
            (self.mark, count, indent) = (mark, run.count, line.indent)
            // "ts", "ts title=\"src/app.ts\"", "ts:src/app.ts", or only the file: "src/app.ts".
            var first = rest.split(separator: " ").first.map(String.init) ?? ""
            var name = ""
            // A pattern is slow, and most blocks only say their language.
            if rest.contains("="), let named = rest.firstMatch(of: /(?:title|file|filename|name)\s*=\s*["']?([^"'\s}]+)/) { name = String(named.1) }
            if let colon = first.firstIndex(of: ":") {
                if name.isEmpty { name = String(first[first.index(after: colon)...]) }
                first = String(first[..<colon])
            }
            if name.isEmpty, first.contains(where: { $0 == "/" || $0 == "." }), let end = first.split(separator: ".").last {
                (name, first) = (first, String(end))
            }
            self.name = name
            language = first.trimmingCharacters(in: CharacterSet(charactersIn: "{}.,"))
        }

        func isClosed(by line: Line) -> Bool { line.text.count >= count && line.text.allSatisfy { $0 == mark } }

        /// The code up to the line that closes it. `index` is at the opening line, and goes on after the closing one.
        func block(in lines: [Line], from index: inout Int) -> Block {
            var body: [String] = []
            index += 1
            while index < lines.count, !isClosed(by: lines[index]) {
                // What the fence is set in by isn't part of the code.
                body.append(String(lines[index].outdented(indent).raw))
                index += 1
            }
            index += 1
            return .code(language: language, name: name, text: body.joined(separator: "\n"))
        }
    }
}

/// Reads lines into blocks. What is inside a list's point or a quote is read the same way, without what it is set in by.
private struct Blocks {
    let isBeingWritten: Bool

    /// `begins` is told the line that each block begins with.
    func read(_ lines: [Markdown.Line], depth: Int, begins: (Int) -> Void = { _ in }) -> [Markdown.Block] {
        var blocks: [Markdown.Block] = []
        var paragraph: [Substring] = []
        var paragraphBegin = 0
        var index = 0
        func add(_ block: Markdown.Block, from line: Int) {
            blocks.append(block)
            begins(line)
        }
        func close(isLast: Bool = false) {
            guard !paragraph.isEmpty else { return }
            let words = Words.read(joined(paragraph), isOpenEnded: isLast && isBeingWritten)
            if !words.isEmpty { add(.paragraph(words), from: paragraphBegin) }
            paragraph = []
        }
        while index < lines.count {
            let line = lines[index]
            let isLastLine = isBeingWritten && index == lines.count - 1
            if line.isBlank {
                close()
                index += 1
            } else if isLastLine, isBeginning(line.text) {
                // The first signs of something that isn't there yet.
                index += 1
            } else if let fence = Markdown.Fence(line) {
                close()
                let first = index
                add(fence.block(in: lines, from: &index), from: first)
            } else if let (level, title) = heading(line.text) {
                close()
                add(.heading(level, Words.read(title, isOpenEnded: isLastLine)), from: index)
                index += 1
            } else if isRule(line.text) {
                close()
                add(.rule, from: index)
                index += 1
            } else if line.text.hasPrefix("<!--") {
                close()
                while index < lines.count, !lines[index].text.contains("-->") { index += 1 }
                index += 1
            } else if line.text.first == ">" {
                close()
                let first = index
                add(quote(in: lines, from: &index, depth: depth), from: first)
            } else if let marker = Marker(line), paragraph.isEmpty || marker.mayInterrupt {
                close()
                let first = index
                add(list(marker, in: lines, from: &index, depth: depth), from: first)
            } else if isTable(at: index, in: lines) {
                close()
                let first = index
                add(.table(table(in: lines, from: &index)), from: first)
            } else if depth == 0, line.indent >= 4, paragraph.isEmpty {
                // Code that is only set in, as in older texts.
                let first = index
                var body: [String] = []
                while index < lines.count, lines[index].indent >= 4 || lines[index].isBlank {
                    body.append(String(lines[index].outdented(4).raw))
                    index += 1
                }
                while body.last?.allSatisfy(\.isWhitespace) == true { body.removeLast() }
                add(.code(language: "", name: "", text: body.joined(separator: "\n")), from: first)
            } else {
                if paragraph.isEmpty { paragraphBegin = index }
                paragraph.append(line.text)
                index += 1
            }
        }
        close(isLast: true)
        return blocks
    }

    /// Lines of one paragraph. Agents break a line where they mean it, but some break every line at a certain
    /// width: such a break is only a space.
    private func joined(_ lines: [Substring]) -> String {
        var text = ""
        for (index, line) in lines.enumerated() {
            guard index > 0 else {
                text = String(line)
                continue
            }
            let above = lines[index - 1]
            let width = above.unicodeScalars.reduce(0) { $0 + ($1.isWide ? 2 : 1) }
            let goesOn = !(above.last.map { $0.endsSentence || ":;…".contains($0.narrow) } ?? true) && (line.first?.isLowercase == true || (line.unicodeScalars.first?.isWide == true && above.unicodeScalars.last?.isWide == true))
            if (66...130).contains(width), goesOn {
                text += (above.unicodeScalars.last?.isWide == true ? "" : " ") + line
            } else {
                text += "\n" + line
            }
        }
        return text
    }

    /// Whether the last line of a text that is being written is only the beginning of a mark.
    private func isBeginning(_ text: Substring) -> Bool {
        guard text.count <= 6, let first = text.first, text.allSatisfy({ $0 == first }) else { return false }
        switch first {
        case "`", "~", "=": return text.count < 3
        case "*", "_": return text.count < 3
        case "-": return text.count == 2
        case "#", ">", "|": return true
        default: return false
        }
    }

    private func heading(_ text: Substring) -> (Int, String)? {
        let marks = text.prefix { $0 == "#" }
        guard (1...6).contains(marks.count), text.dropFirst(marks.count).first?.isWhitespace == true else { return nil }
        var title = text.dropFirst(marks.count).trimmingCharacters(in: .whitespaces)
        // A heading may be closed with more of them: "## Title ##".
        if let end = title.range(of: #"\s+#+$"#, options: .regularExpression) { title.removeSubrange(end) }
        return (marks.count, title)
    }

    private func isRule(_ text: Substring) -> Bool {
        let marks = text.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    // MARK: Quotes

    private func quote(in lines: [Markdown.Line], from index: inout Int, depth: Int) -> Markdown.Block {
        var inside: [Markdown.Line] = []
        while index < lines.count, lines[index].text.first == ">" {
            let rest = lines[index].text.dropFirst()
            inside.append(Markdown.Line(rest.first == " " ? rest.dropFirst() : rest))
            index += 1
        }
        // "[!NOTE]" and its like say what kind of note it is. That is told in a word.
        if let first = inside.first, first.text.hasPrefix("[!"), let kind = first.text.wholeMatch(of: /\[!([A-Za-z]+)\]/) {
            inside[0] = Markdown.Line("**\(String(kind.1).capitalized)**")
            inside.insert(Markdown.Line(""), at: 1)
        }
        return .quote(read(inside, depth: depth + 1))
    }

    // MARK: Lists

    /// What a point of a list begins with: a dash, or a number.
    private struct Marker {
        let number: Int?
        let indent: Int
        /// Where its words begin, in columns.
        let offset: Int
        let rest: Substring

        init?(_ line: Markdown.Line) {
            var rest = line.text
            var wide = 1
            if let first = rest.first, "-*+•●▪◦‣".contains(first) {
                rest = rest.dropFirst()
                number = nil
            } else {
                let digits = rest.prefix { $0.isASCII && $0.isNumber }
                guard (1...9).contains(digits.count), let value = Int(digits) else { return nil }
                rest = rest.dropFirst(digits.count)
                guard rest.first == "." || rest.first == ")" else { return nil }
                rest = rest.dropFirst()
                (number, wide) = (value, digits.count + 1)
            }
            guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
            let spaces = rest.prefix { $0 == " " || $0 == "\t" }
            indent = line.indent
            offset = line.indent + wide + (rest.isEmpty || spaces.count > 4 ? 1 : max(1, spaces.count))
            self.rest = rest.dropFirst(spaces.count)
        }

        /// A line of a paragraph that happens to begin with a year is no list.
        var mayInterrupt: Bool { !rest.isEmpty && (number ?? 0) < 100 }
    }

    private func list(_ first: Marker, in lines: [Markdown.Line], from index: inout Int, depth: Int) -> Markdown.Block {
        var items: [Markdown.Item] = []
        var isLoose = false
        var marker = first
        while true {
            var inside = [Markdown.Line(marker.rest)]
            var next: Marker?
            index += 1
            while index < lines.count {
                let line = lines[index]
                if line.isBlank {
                    // After an empty line, what is set in still belongs to the point.
                    guard let after = lines[index...].firstIndex(where: { !$0.isBlank }) else {
                        index = lines.count
                        break
                    }
                    if lines[after].indent >= marker.indent + 2 {
                        inside.append(contentsOf: lines[index..<after])
                        isLoose = true
                        index = after
                        continue
                    }
                    if let sibling = sibling(of: first, lines[after]) {
                        (next, isLoose) = (sibling, true)
                        index = after
                    }
                    break
                }
                if line.indent >= marker.indent + 2 {
                    // Some set it in by less than the words above it: all that it has is taken away then.
                    inside.append(line.outdented(marker.offset))
                    index += 1
                } else {
                    next = sibling(of: first, line)
                    break
                }
            }
            items.append(item(marker, inside, depth: depth))
            guard let following = next else { break }
            marker = following
        }
        return .list(items, isLoose: isLoose && items.contains { $0.blocks.count > 1 || $0.blocks.isLong })
    }

    /// The next point of the same list, if the line is one.
    private func sibling(of first: Marker, _ line: Markdown.Line) -> Marker? {
        guard !isRule(line.text), let marker = Marker(line), (marker.number == nil) == (first.number == nil) else { return nil }
        return marker
    }

    private func item(_ marker: Marker, _ lines: [Markdown.Line], depth: Int) -> Markdown.Item {
        var lines = lines
        var mark: Markdown.Item.Mark = marker.number.map { .number($0) } ?? .point
        for (sign, isDone) in [("[ ]", false), ("[x]", true), ("[X]", true)] where lines[0].text.hasPrefix(sign) {
            let rest = lines[0].text.dropFirst(3)
            guard rest.isEmpty || rest.first == " " else { continue }
            lines[0] = Markdown.Line(rest)
            mark = .toDo(isDone: isDone)
            break
        }
        return Markdown.Item(mark, read(lines, depth: depth + 1))
    }

    // MARK: Tables

    private func isTable(at index: Int, in lines: [Markdown.Line]) -> Bool {
        let line = lines[index]
        guard line.text.contains("|") else { return false }
        if hasTableLine(under: index, in: lines) { return true }
        // While it is written, the head stands there before the line under it does.
        guard isBeingWritten, line.text.first == "|" else { return false }
        return line.text.count > 1 && index + 1 >= lines.count
            || index + 2 == lines.count && lines[index + 1].text.allSatisfy { "|-: ".contains($0) }
    }

    private func hasTableLine(under index: Int, in lines: [Markdown.Line]) -> Bool {
        index + 1 < lines.count && isTableLine(lines[index + 1].text)
    }

    private func table(in lines: [Markdown.Line], from index: inout Int) -> Markdown.Table {
        let hasLine = hasTableLine(under: index, in: lines)
        let head = cells(lines[index].text)
        let sides: [Markdown.Side] = hasLine ? cells(lines[index + 1].text).map { cell in
            cell.hasSuffix(":") ? (cell.hasPrefix(":") ? .center : .trailing) : .leading
        } : []
        index = min(lines.count, index + 2)
        var rows: [[[Markdown.Span]]] = []
        while index < lines.count, lines[index].text.contains("|") {
            let isOpen = isBeingWritten && index == lines.count - 1
            let row = cells(lines[index].text).prefix(head.count).map { Words.read($0, isOpenEnded: isOpen) }
            rows.append(row + Array(repeating: [], count: head.count - row.count))
            index += 1
        }
        return Markdown.Table(
            head: head.map { Words.read($0) }, rows: rows,
            sides: Array((sides + Array(repeating: .leading, count: max(0, head.count - sides.count))).prefix(head.count))
        )
    }

    /// The line under a table's head: only bars, dashes and colons.
    private func isTableLine(_ text: Substring) -> Bool {
        text.contains("-") && text.contains("|") && text.allSatisfy { "|-: ".contains($0) }
    }

    private func cells(_ line: Substring) -> [String] {
        var words = line
        if words.first == "|" { words = words.dropFirst() }
        if words.last == "|", !words.hasSuffix("\\|") { words = words.dropLast() }
        var cells: [String] = []
        var cell = ""
        var isEscaped = false
        for letter in words {
            if isEscaped {
                // Only the bar's own escape is the table's. The others are for the words in it.
                cell += letter == "|" ? "|" : "\\\(letter)"
                isEscaped = false
            } else if letter == "\\" {
                isEscaped = true
            } else if letter == "|" {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(letter)
            }
        }
        cells.append((cell + (isEscaped ? "\\" : "")).trimmingCharacters(in: .whitespaces))
        return cells
    }
}

extension [Markdown.Block] {
    /// Whether it is a paragraph of more than a line or two, which needs room around it.
    fileprivate var isLong: Bool {
        contains { if case .paragraph(let words) = $0 { words.reduce(0) { $0 + $1.text.count } > 140 } else { false } }
    }

    /// The words alone, a line for each block that has any.
    fileprivate var lines: [String] {
        flatMap { block -> [String] in
            switch block {
            case .paragraph(let words), .heading(_, let words): [words.map(\.text).joined()]
            case .list(let items, _): items.flatMap { $0.blocks.lines }
            case .code(_, _, let text): [text]
            case .quote(let blocks): blocks.lines
            case .table(let table): ([table.head] + table.rows).map { $0.map { $0.map(\.text).joined() }.joined(separator: " ") }
            case .rule: []
            }
        }
    }
}

extension String {
    /// The words without Markdown's marks, for a place that shows one plain line.
    public var plain: String {
        Markdown.blocks(of: self).lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
