import Foundation

/// A table that is written as text: its values between commas, semicolons or tabs, and a line for each row.
public struct SheetRows: Equatable, Sendable {
    /// What stands over the columns: the first line.
    public var names: [String]
    public var rows: [[String]]
    /// The columns that have only numbers in them.
    private var numbers: Set<Int>

    /// Nobody reads more of one in a preview.
    public static let most = 20_000
    private static let mostColumns = 200

    public init(_ text: String) {
        let sign = Self.sign(of: text)
        var lines: [[String]] = []
        var (line, word, isQuoted) = ([String](), "", false)
        func close() {
            if line.count < Self.mostColumns { line.append(word) }
            word = ""
        }
        var rest = Substring(text)
        while let letter = rest.popFirst(), lines.count <= Self.most {
            if isQuoted {
                // Two marks in a row are one that belongs to the words.
                if letter == "\"" { if rest.first == "\"" { word.append(rest.removeFirst()) } else { isQuoted = false } } else { word.append(letter) }
            } else if letter == "\"", word.isEmpty {
                isQuoted = true
            } else if letter == sign {
                close()
            } else if letter.isNewline {
                close()
                if line != [""] { lines.append(line) }
                line = []
            } else {
                word.append(letter)
            }
        }
        if !word.isEmpty || !line.isEmpty {
            close()
            lines.append(line)
        }
        let wide = lines.map(\.count).max() ?? 0
        names = (lines.first ?? []) + Array(repeating: "", count: max(0, wide - (lines.first?.count ?? 0)))
        rows = Array(lines.dropFirst())
        let body = rows.prefix(200)
        numbers = Set((0..<wide).filter { column in
            let words = body.compactMap { $0.indices.contains(column) && !$0[column].isEmpty ? $0[column] : nil }
            return !words.isEmpty && words.allSatisfy(Self.isNumber)
        })
    }

    public func isNumber(_ column: Int) -> Bool { numbers.contains(column) }

    private static func isNumber(_ word: String) -> Bool {
        let plain = word.trimmingCharacters(in: .whitespaces)
        return plain.contains(where: \.isNumber) && plain.allSatisfy { $0.isNumber || ".,-+%$€£¥ ".contains($0) }
    }

    /// What stands between the values: whatever the first line has most of.
    private static func sign(of text: String) -> Character {
        let first = text.prefix { !$0.isNewline }
        return [",", ";", "\t"].max { a, b in first.count { $0 == a } < first.count { $0 == b } } ?? ","
    }
}
