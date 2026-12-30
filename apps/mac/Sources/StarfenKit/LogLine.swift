import Foundation

/// A line that a program wrote, in the few parts that are told apart: when it was, which is the same in every line, what
/// can be opened, and what went wrong.
public struct LogLine: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case plain, faint, path, bad
        case link(String)
    }

    public struct Part: Sendable, Equatable {
        public var text: String
        public var kind: Kind

        public init(_ text: String, _ kind: Kind = .plain) { (self.text, self.kind) = (text, kind) }
    }

    public let parts: [Part]

    public init(_ line: some StringProtocol) {
        let line = String(line), rest: Kind = Self.namesError(line[...]) ? .bad : .plain
        var parts: [Part] = [], at = line.startIndex
        func add(_ range: Range<String.Index>, _ kind: Kind) {
            guard range.lowerBound >= at else { return }
            if at < range.lowerBound { parts.append(Part(String(line[at..<range.lowerBound]), rest)) }
            parts.append(Part(String(line[range]), kind))
            at = range.upperBound
        }
        // The time, and whatever stands before it. Words there would say something of their own.
        if let time = line.prefixMatch(of: /.{0,60}?\d{1,2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z| ?[+-]\d{2}:?\d{2}| [AP]M)?[\])]?\s+/), time.range.upperBound < line.endIndex, !time.output.contains(/[A-Za-z]{4}/) {
            add(time.range, .faint)
        }
        for found in line[at...].matches(of: /(https?:\/\/[^\s"'<>)]+)|(?:^|[\s"'(=])((?:~|\.{1,2})?\/[^\s"':,;)]+)|"\s([45]\d\d)(?!\S)/) {
            if let link = found.output.1 { add(link.startIndex..<link.endIndex, .link(String(link))) }
            if let path = found.output.2 { add(path.startIndex..<path.endIndex, rest == .bad ? .bad : .path) }
            if let code = found.output.3 { add(code.startIndex..<code.endIndex, .bad) }
        }
        if at < line.endIndex { parts.append(Part(String(line[at...]), rest)) }
        self.parts = parts
    }

    /// Whether it says that something went wrong, and what: "Error: no space left".
    public static func namesError(_ line: Substring) -> Bool { line.contains(/(?i)(error|fatal|panic\w*|exception)\b.*:\s*\S/) }
}
