#if DEMO
import Foundation

/// An owner, their agent and a task from `scenarios/`, by keys such as `files.plan`.
/// The same words that the server's tests use, read the same way.
public struct Scenario: Sendable {
    enum Word: Equatable, Sendable {
        case one(String)
        case many([String])
    }

    /// Why a file can't be read, and on which line.
    public struct Wrong: Error, Equatable, CustomStringConvertible {
        public var file: String
        public var line: Int
        public var why: String

        public var description: String { "\(file):\(line): \(why)" }
    }

    private var words: [String: Word]

    /// The owner, agent and task of these names. The owner's keys start with `owner.`, the
    /// agent's with `agent.`, and the others with the section they are in.
    public init(folder: URL, owner: String = "mia", agent: String = "fen", task: String = "trip") throws {
        let files = [
            ("owner.", "owners/\(owner).toml"),
            ("agent.", "agents/\(agent).toml"),
            ("", "tasks/\(task).toml"),
            ("", "shared.toml"),
        ]
        var words: [String: Word] = [:]
        for (prefix, name) in files {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            do {
                for (key, word) in try Self.read(text) {
                    guard words.updateValue(word, forKey: prefix + key) == nil else {
                        throw Wrong(file: name, line: 0, why: "`\(prefix + key)` is there twice")
                    }
                }
            } catch var wrong as Wrong {
                wrong.file = name
                throw wrong
            }
        }
        self.words = words
    }

    init(words: [String: Word]) {
        self.words = words
    }

    /// The text of a key. A key that isn't there is a mistake in the code, so it stops the program.
    public subscript(key: String) -> String {
        switch words[key] {
        case .one(let text): return text
        case .many: fatalError("`\(key)` is a list")
        case nil: fatalError("the scenario has no `\(key)`")
        }
    }

    /// A list, such as `choice.options`.
    public func list(_ key: String) -> [String] {
        guard case .many(let all) = words[key] else { fatalError("the scenario has no list `\(key)`") }
        return all
    }

    public func has(_ key: String) -> Bool {
        words[key] != nil
    }

    /// `template` with each `{key}` in it replaced, as in `{folders.photos}/{files.photo}`.
    public func fill(_ template: String) -> String {
        var filled = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            guard let close = rest[open...].firstIndex(of: "}") else {
                fatalError("`\(template)` has a { without its }")
            }
            filled += rest[..<open]
            filled += self[String(rest[rest.index(after: open)..<close])]
            rest = rest[rest.index(after: close)...]
        }
        return filled + rest
    }

    /// The words in a file, by `section.key`: `key = "text"` or `key = ["text", …]`, under `[section]`s.
    static func read(_ text: String) throws -> [(String, Word)] {
        var found: [(String, Word)] = []
        var section = ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var at = 0
        while at < lines.count {
            let number = at + 1
            let line = lines[at].trimmingCharacters(in: .whitespaces)
            at += 1
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                let name = line.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                section = try named(name, at: number) + "."
                continue
            }
            guard let equals = line.firstIndex(of: "=") else {
                throw Wrong(file: "", line: number, why: "a line is `key = value`")
            }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            var word: Word?
            while word == nil {
                var reader = Reader(value)
                do {
                    word = try reader.word()
                } catch Reader.Stop.goesOn {
                    guard at < lines.count else {
                        throw Wrong(file: "", line: number, why: "a list without its end")
                    }
                    value += "\n" + lines[at]
                    at += 1
                } catch Reader.Stop.wrong(let why) {
                    throw Wrong(file: "", line: number, why: why)
                }
            }
            found.append((section + (try named(key, at: number)), word!))
        }
        return found
    }

    /// A key or a section's name, as long as it has only letters, digits, `_`, `-` and `.`.
    private static func named(_ name: String, at line: Int) throws -> String {
        let fine = !name.isEmpty && name.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "_-.".unicodeScalars.contains(scalar))
        }
        guard fine else {
            throw Wrong(file: "", line: line, why: "a name has only letters, digits, _, - and .")
        }
        return name
    }
}

/// Reads one value: text in double quotes, or a list of them, and then at most a comment.
private struct Reader {
    enum Stop: Error {
        /// A list that isn't closed yet: the next line belongs to it.
        case goesOn
        case wrong(String)
    }

    private let characters: [Character]
    private var at = 0

    init(_ text: String) {
        characters = Array(text)
    }

    private var peek: Character? { at < characters.count ? characters[at] : nil }

    private mutating func next() -> Character? {
        guard at < characters.count else { return nil }
        defer { at += 1 }
        return characters[at]
    }

    private mutating func take(_ wanted: Character) -> Bool {
        guard peek == wanted else { return false }
        at += 1
        return true
    }

    mutating func word() throws -> Scenario.Word {
        let word: Scenario.Word
        if take("[") {
            var all: [String] = []
            while true {
                skip()
                if take("]") { break }
                switch peek {
                case nil: throw Stop.goesOn
                case "\"": all.append(try quoted())
                default: throw Stop.wrong("a list holds only text in double quotes")
                }
                skip()
                if !take(","), let after = peek, after != "]" {
                    throw Stop.wrong("a comma goes between two texts")
                }
            }
            word = .many(all)
        } else {
            word = .one(try quoted())
        }
        skip()
        guard next() == nil else { throw Stop.wrong("only a comment may follow a value") }
        return word
    }

    /// Text in double quotes, on one line, with `\"`, `\\`, `\n` and `\t` in it if need be.
    private mutating func quoted() throws -> String {
        guard next() == "\"" else { throw Stop.wrong("text is in double quotes") }
        var text = ""
        while true {
            switch next() {
            case "\"": return text
            case "\\":
                switch next() {
                case "\"": text.append("\"")
                case "\\": text.append("\\")
                case "n": text.append("\n")
                case "t": text.append("\t")
                default: throw Stop.wrong("only \\\", \\\\, \\n and \\t can follow a \\")
                }
            case "\n", nil: throw Stop.wrong("text ends on the line it starts")
            case let character?: text.append(character)
            }
        }
    }

    /// Spaces, line breaks and comments.
    private mutating func skip() {
        while let character = peek, character.isWhitespace || character == "#" {
            at += 1
            if character == "#" {
                while let rest = peek, rest != "\n" { at += 1 }
            }
        }
    }
}

extension Scenario {
    /// Where `scenarios/` is: inside the app, or in the repository while it is developed and runs from its sources.
    public static func folder(bundle: Bundle = .main) -> URL? {
        var places: [URL] = []
        if let named = ProcessInfo.processInfo.environment["STARFEN_SCENARIOS"] {
            places.append(URL(fileURLWithPath: named))
        }
        if let resources = bundle.resourceURL {
            places.append(resources.appendingPathComponent("scenarios"))
        }
        #if DEBUG
        // From `apps/mac/Sources/StarfenDemo/Scenario.swift` up to the repository.
        let repository = (1...5).reduce(URL(fileURLWithPath: #filePath)) { folder, _ in folder.deletingLastPathComponent() }
        places.append(repository.appendingPathComponent("scenarios"))
        #endif
        return places.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("shared.toml").path) }
    }
}
#endif
