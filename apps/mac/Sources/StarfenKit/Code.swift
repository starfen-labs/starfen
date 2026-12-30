import Foundation

/// Code as it is shown: which of its words are what, told well enough to color them. It is no compiler:
/// each language is known by its words, its quotes and its notes.
public enum Code {
    public enum Kind: CaseIterable, Sendable {
        /// A word of the language itself, and a name that is called or made here.
        case keyword, name
        case type, text, number, note, property, variable, tag
        /// Brackets, commas and the like, which step back.
        case sign
        /// In a change: what came, what went, and where that is.
        case added, removed, place
        /// What a command printed, as opposed to the command.
        case output
    }

    public struct Token: Equatable, Sendable {
        public var kind: Kind
        /// Counted as `NSString` does.
        public var range: NSRange

        public init(_ kind: Kind, _ range: NSRange) {
            self.kind = kind
            self.range = range
        }
    }

    /// More than this is shown in one color: nobody reads it as an answer.
    public static let most = 60_000

    public static func tokens(of text: String, language: String, most: Int = Code.most) -> [Token] {
        guard text.utf16.count <= most else { return [] }
        var reader = CodeReader(text)
        let known = language.isEmpty ? guess(text) : language.lowercased()
        switch known {
        case "", "text", "txt", "plain", "plaintext", "output", "log", "markdown", "md": return []
        case "diff", "patch": reader.readChange()
        case "json", "jsonc", "json5", "jsonl": reader.readJSON()
        case "yaml", "yml": reader.readKeys(until: ":")
        case "toml", "ini", "cfg", "conf", "env", "dotenv", "properties", "editorconfig", "gitconfig": reader.readKeys(until: "=")
        case "html", "htm", "xml", "svg", "xhtml", "plist", "vue", "svelte", "astro": reader.readPage()
        case "css", "scss", "sass", "less": reader.readStyle(to: reader.count)
        case "sh", "bash", "zsh", "fish", "shell", "console", "terminal", "shellsession", "shell-session", "dockerfile", "docker", "makefile", "make":
            reader.readShell(known)
        default: reader.read(Grammar.of(known), to: reader.count, hasTags: ["jsx", "tsx", "js", "javascript"].contains(known))
        }
        return reader.tokens
    }

    /// What a language is called, for the line over the code. Plain words have no name.
    public static func title(of language: String) -> String {
        let names = [
            "js": "JavaScript", "javascript": "JavaScript", "mjs": "JavaScript", "jsx": "JSX", "ts": "TypeScript", "typescript": "TypeScript", "tsx": "TSX",
            "py": "Python", "python": "Python", "python3": "Python", "rb": "Ruby", "rs": "Rust", "kt": "Kotlin", "cs": "C#", "csharp": "C#", "cpp": "C++", "c++": "C++",
            "objc": "Objective-C", "php": "PHP", "sh": "Shell", "bash": "Shell", "zsh": "Shell", "shell": "Shell", "console": "Terminal", "terminal": "Terminal",
            "shellsession": "Terminal", "json": "JSON", "jsonc": "JSON", "json5": "JSON", "yaml": "YAML", "yml": "YAML", "toml": "TOML", "ini": "INI", "env": "Environment",
            "html": "HTML", "htm": "HTML", "xml": "XML", "svg": "SVG", "css": "CSS", "scss": "SCSS", "sql": "SQL", "graphql": "GraphQL", "md": "Markdown",
            "diff": "Changes", "patch": "Changes", "text": "", "txt": "", "plain": "", "plaintext": "", "golang": "Go",
        ]
        return names[language.lowercased()] ?? language.prefix(1).uppercased() + language.dropFirst()
    }

    /// The language of a file, as its name tells it. A file of plain words, or a table, has none.
    public static func language(of file: String) -> String {
        let name = (file.split(separator: "/").last.map(String.init) ?? "").lowercased()
        let whole = [
            "dockerfile": "dockerfile", "containerfile": "dockerfile", "makefile": "makefile", "justfile": "makefile", "gemfile": "rb", "rakefile": "rb", "podfile": "rb",
            ".zshrc": "sh", ".zprofile": "sh", ".bashrc": "sh", ".bash_profile": "sh", ".profile": "sh", ".gitconfig": "ini", ".editorconfig": "ini", ".npmrc": "ini",
            "cargo.lock": "toml", "poetry.lock": "toml", "package.resolved": "json",
        ]
        if let known = whole[name] { return known }
        if name.hasPrefix(".env") { return "env" }
        guard let point = name.lastIndex(of: "."), point != name.startIndex else { return "text" }
        let ending = String(name[name.index(after: point)...])
        let same = ["cjs": "js", "mts": "ts", "cts": "ts", "pyw": "py", "kts": "kt", "cxx": "cpp", "hxx": "hpp", "hh": "hpp", "ino": "cpp", "webmanifest": "json", "map": "json", "geojson": "json", "ipynb": "json", "xcconfig": "ini", "entitlements": "xml", "xib": "xml", "storyboard": "xml"]
        if let known = same[ending] { return known }
        return ["csv", "tsv", "lock", "rst", "adoc", "srt", "vtt"].contains(ending) || ending.isEmpty ? "text" : ending
    }

    /// What code is that nobody named, when its first words give it away.
    static func guess(_ text: String) -> String {
        let start = text.drop(while: \.isWhitespace)
        guard let first = start.first else { return "" }
        if first == "{" || first == "[", start.contains("\":") { return "json" }
        if first == "<", let next = start.dropFirst().first, next.isLetter || next == "!" || next == "?", start.contains(">") { return "html" }
        if start.hasPrefix("diff --git") || start.hasPrefix("@@ ") || start.hasPrefix("--- ") && start.contains("\n+++ ") { return "diff" }
        if start.hasPrefix("#!") { return start.prefix { $0 != "\n" }.contains("python") ? "python" : "sh" }
        let word = start.prefix { !$0.isWhitespace }
        if ["$", "sudo"].contains(word) || shellCommands.contains(String(word)) { return "sh" }
        if ["select", "insert", "update", "delete", "create", "alter", "with"].contains(word.lowercased()), start.contains(";") || start.localizedCaseInsensitiveContains(" from ") { return "sql" }
        return ""
    }

    private static let shellCommands: Set<String> = [
        "npm", "npx", "pnpm", "yarn", "bun", "node", "deno", "git", "gh", "curl", "wget", "cd", "ls", "mkdir", "rm", "cp", "mv", "cat", "echo", "export", "source",
        "pip", "pip3", "python", "python3", "uv", "brew", "docker", "cargo", "rustup", "swift", "xcrun", "go", "make", "kubectl", "ssh", "scp", "tar", "chmod",
        "claude", "codex", "opencode", "starfen", "apt", "apt-get", "systemctl", "open", "touch", "grep", "find", "sed", "awk", "psql", "ollama",
    ]
}

/// What a language is known by.
struct Grammar {
    var keywords: Set<String>
    /// What begins a note that runs to the end of its line.
    var notes = ["//"]
    var hasLongNotes = true
    var quotes = "\"'"
    /// Quotes that may hold more than a line, the longest first.
    var longQuotes = ["\"\"\""]
    /// Whether its words are the same in capitals.
    var isLoud = false
    /// Whether a quote before a name can say how long something lives, as in Rust.
    var hasLifetimes = false

    private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    static let constants = words("true false null nil None True False undefined NaN Infinity self this super Self")
    /// After these comes the name of something that is made here: a function, or a type.
    static let makers = words("func function fn def fun sub proc macro")
    static let typeMakers = words("class struct enum trait interface protocol extension impl actor type typealias namespace module object record union")

    private static let shared = words("""
        if else for while do switch case default break continue return in is as new delete try catch finally throw throws import export from package public private protected \
        static final abstract class struct enum interface extends implements const let var void
        """)

    static func of(_ language: String) -> Grammar {
        switch language {
        case "swift":
            Grammar(keywords: shared.union(words("""
                func guard defer extension protocol init deinit subscript associatedtype typealias where some any async await actor isolated nonisolated inout mutating override \
                open internal fileprivate lazy weak unowned rethrows repeat fallthrough operator indirect convenience required get set willSet didSet macro consuming borrowing
                """)), quotes: "\"")
        case "rs", "rust":
            Grammar(keywords: shared.union(words("fn mut pub use mod impl trait match loop ref move where unsafe extern crate dyn async await type")), longQuotes: [], hasLifetimes: true)
        case "py", "python", "python3", "pyi":
            Grammar(keywords: words("""
                def class return if elif else for while in not and or is import from as with try except finally raise yield lambda pass break continue global nonlocal assert \
                del async await match case type
                """), notes: ["#"], hasLongNotes: false, longQuotes: ["\"\"\"", "'''"])
        case "rb", "ruby":
            Grammar(keywords: words("def class module end if elsif else unless while until for in do return yield begin rescue ensure raise require require_relative include extend attr_accessor attr_reader then case when and or not super new"), notes: ["#"], hasLongNotes: false, longQuotes: [])
        case "ex", "exs", "elixir":
            Grammar(keywords: words("def defp defmodule defstruct do end if else unless case cond when fn use import alias require raise rescue after with for in and or not"), notes: ["#"], hasLongNotes: false)
        case "r", "julia", "jl", "perl", "pl", "nim":
            Grammar(keywords: shared.union(words("function end elseif sub my our use library module mutable local proc")), notes: ["#"], hasLongNotes: false, longQuotes: [])
        case "go", "golang":
            Grammar(keywords: words("package import func return if else for range switch case default break continue fallthrough go defer chan select struct interface map type var const goto"), longQuotes: ["`"])
        case "lua":
            Grammar(keywords: words("function local end if then elseif else for while do repeat until return break in and or not"), notes: ["--"], hasLongNotes: false, longQuotes: [])
        case "hs", "haskell", "elm":
            Grammar(keywords: words("module import where let in if then else case of data type newtype class instance deriving do qualified as hiding"), notes: ["--"], hasLongNotes: false, quotes: "\"", longQuotes: [])
        case "sql", "mysql", "psql", "postgresql", "sqlite", "plsql":
            Grammar(keywords: words("""
                SELECT FROM WHERE INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE ALTER DROP INDEX VIEW JOIN LEFT RIGHT INNER OUTER FULL CROSS ON AS AND OR NOT NULL IS IN \
                LIKE BETWEEN ORDER BY GROUP HAVING LIMIT OFFSET UNION ALL DISTINCT CASE WHEN THEN ELSE END PRIMARY KEY FOREIGN REFERENCES UNIQUE DEFAULT CHECK CONSTRAINT \
                EXISTS WITH RETURNING ASC DESC BEGIN COMMIT ROLLBACK TRANSACTION IF ADD COLUMN CASCADE
                """), notes: ["--"], quotes: "'\"`", longQuotes: [], isLoud: true)
        case "kt", "kotlin", "scala", "java", "cs", "csharp", "dart":
            Grammar(keywords: shared.union(words("""
                fun val object companion data sealed when override open internal lateinit by suspend inline def trait extends with match given using namespace foreach string int \
                bool double float long char byte short var async await yield get set readonly virtual partial record boolean instanceof synchronized native
                """)))
        case "c", "h", "cpp", "c++", "cc", "hpp", "objc", "m", "mm", "zig", "arduino", "glsl", "metal", "wgsl", "hlsl":
            Grammar(keywords: shared.union(words("""
                int char float double long short unsigned signed bool auto extern register sizeof typedef union volatile inline namespace template typename using virtual \
                override constexpr nullptr operator friend explicit mutable goto fn pub comptime vec2 vec3 vec4 half fragment vertex kernel uniform
                """)), longQuotes: [])
        case "php":
            Grammar(keywords: shared.union(words("function echo print use namespace trait require include require_once include_once foreach elseif endif endforeach global isset unset fn match readonly")), notes: ["//", "#"], longQuotes: [])
        default:
            // JavaScript and its family, and whatever isn't known.
            Grammar(keywords: shared.union(words("""
                function async await yield of typeof instanceof debugger with get set declare type namespace readonly keyof infer satisfies override asserts unique symbol \
                string number boolean any unknown never object fn def fun func use mod match where end then
                """)), longQuotes: ["`"])
        }
    }
}

/// Goes through code letter by letter, and notes what is found.
struct CodeReader {
    private let units: [UInt16]
    private var at = 0
    private(set) var tokens: [Code.Token] = []
    var count: Int { units.count }

    init(_ text: String) { units = Array(text.utf16) }

    // MARK: Steps

    private func peek(_ ahead: Int = 0) -> UInt16 { at + ahead < units.count && at + ahead >= 0 ? units[at + ahead] : 0 }

    private func begins(with words: String, at place: Int) -> Bool {
        var index = place
        for unit in words.utf16 {
            guard index < units.count, units[index] == unit else { return false }
            index += 1
        }
        return true
    }

    private mutating func note(_ kind: Code.Kind, from start: Int, to end: Int? = nil) {
        let end = end ?? at
        guard end > start else { return }
        tokens.append(Code.Token(kind, NSRange(location: start, length: end - start)))
    }

    private func word(from start: Int, to end: Int) -> String { String(decoding: units[start..<end], as: UTF16.self) }
    private func lineEnd(from start: Int) -> Int { units[start...].firstIndex(of: 10) ?? units.count }

    /// Words between quotes, with what a backslash takes the meaning from. Without an end they run to that of the line.
    private mutating func quoted(_ quote: UInt16, to end: Int, isLong: Bool = false) {
        let start = at
        at += 1
        while at < end, units[at] != quote {
            if units[at] == 10, !isLong { break }
            at += units[at] == 92 ? 2 : 1
        }
        at = min(end, at < end && units[at] == quote ? at + 1 : at)
        note(.text, from: start)
    }

    private mutating func number(to end: Int) {
        let start = at
        while at < end, units[at].isWord || units[at] == 46 && peek(1).isDigit || (units[at] == 45 || units[at] == 43) && [69, 101].contains(peek(-1)) && !begins(with: "0x", at: start) { at += 1 }
        if peek() == 37 { at += 1 }
        note(.number, from: start)
    }

    // MARK: Programs

    mutating func read(_ grammar: Grammar, to end: Int, hasTags: Bool = false) {
        var last = ""
        // How deep the braces were where each tag began that is still open.
        var tags: [Int] = []
        var braces = 0
        while at < end {
            let unit = units[at]
            if unit.isSpace {
                at += 1
                continue
            }
            if let mark = grammar.notes.first(where: { begins(with: $0, at: at) }), mark != "#" || peek(-1) != 38 {
                let start = at
                at = min(end, lineEnd(from: at))
                note(.note, from: start)
                continue
            }
            if grammar.hasLongNotes, begins(with: "/*", at: at) {
                let start = at
                at += 2
                while at < end, !begins(with: "*/", at: at) { at += 1 }
                at = min(end, at + 2)
                note(.note, from: start)
                continue
            }
            if let quote = grammar.longQuotes.first(where: { begins(with: $0, at: at) }) {
                let start = at
                at += quote.utf16.count
                while at < end, !begins(with: quote, at: at) { at += units[at] == 92 ? 2 : 1 }
                at = min(end, at + quote.utf16.count)
                note(.text, from: start)
                last = "\""
                continue
            }
            if hasTags, unit == 60, isTag(after: last) {
                let start = at
                at += peek(1) == 47 ? 2 : 1
                while at < end, units[at].isWord || units[at] == 46 || units[at] == 45 { at += 1 }
                note(.tag, from: start)
                tags.append(braces)
                last = "<"
                continue
            }
            if let open = tags.last, open == braces {
                if unit == 62 || unit == 47 && peek(1) == 62 {
                    let start = at
                    at += unit == 62 ? 1 : 2
                    note(.tag, from: start)
                    tags.removeLast()
                    last = ">"
                    continue
                }
                if unit.isLetter {
                    let start = at
                    while at < end, units[at].isWord || units[at] == 45 { at += 1 }
                    note(.property, from: start)
                    continue
                }
            }
            if unit < 128, grammar.quotes.utf16.contains(unit) {
                if grammar.hasLifetimes, unit == 39, peek(1).isLetter, peek(2) != 39 {
                    let start = at
                    at += 1
                    while at < end, units[at].isWord { at += 1 }
                    note(.variable, from: start)
                } else {
                    quoted(unit, to: end)
                }
                last = "\""
                continue
            }
            if unit.isDigit {
                number(to: end)
                last = "0"
                continue
            }
            if unit.isLetter || unit == 36 {
                let start = at
                while at < end, units[at].isWord || units[at] == 36 { at += 1 }
                last = name(from: start, to: at, after: last, grammar, end: end)
                continue
            }
            if unit == 64 || unit == 35, peek(1).isLetter || peek(1) == 91 {
                // An attribute, or what is for the compiler: @State, #include, #[derive(Debug)].
                let start = at
                at += 1
                if peek() == 91 {
                    while at < end, units[at] != 93, units[at] != 10 { at += 1 }
                    at = min(end, at + 1)
                } else {
                    while at < end, units[at].isWord || units[at] == 46 { at += 1 }
                }
                note(.variable, from: start)
                last = "@"
                continue
            }
            if unit == 123 { braces += 1 } else if unit == 125 { braces -= 1 }
            if unit < 128 { note(.sign, from: at, to: at + 1) }
            last = unit < 128 ? String(UnicodeScalar(UInt8(unit))) : ""
            at += 1
        }
    }

    /// A tag stands where a value may: not after a name, as the brackets of a type do.
    private func isTag(after last: String) -> Bool {
        let next = peek(1)
        guard next.isLetter || next == 47 || next == 62 else { return false }
        return last.isEmpty || "(,=?:{}>;&|[<".contains(last) || last == "return" || last == ">" || next == 47
    }

    /// Notes what a name is, and returns it for whatever comes after it.
    private mutating func name(from start: Int, to end: Int, after last: String, _ grammar: Grammar, end most: Int) -> String {
        let word = word(from: start, to: end)
        // The letters before a quote, as in f"…", belong to it.
        if word.count <= 2, peek() == 34 || peek() == 39, "rbfuRBFU".contains(word.first ?? " "), grammar.notes == ["#"] || word == "b" {
            note(.text, from: start)
            return word
        }
        let isKeyword = grammar.isLoud ? grammar.keywords.contains(word.uppercased()) : grammar.keywords.contains(word)
        var next = end
        while next < most, units[next] == 32 { next += 1 }
        let after = next < most ? units[next] : 0
        if last == "." {
            if after == 40, next == end { note(.name, from: start) }
        } else if isKeyword, !(after == 58 && last == "{" || last == ",") {
            note(.keyword, from: start)
        } else if Grammar.constants.contains(word) {
            note(.number, from: start)
        } else if Grammar.makers.contains(last) {
            note(.name, from: start)
        } else if Grammar.typeMakers.contains(last) {
            note(.type, from: start)
        } else if after == 40, next == end || grammar.isLoud {
            note(units[start].isUpper && !grammar.isLoud ? .type : .name, from: start)
        } else if after == 33, next == end, next + 1 < most, [40, 91, 123].contains(units[next + 1]) {
            note(.name, from: start)
        } else if units[start].isUpper, !grammar.isLoud, word.count > 1, word != word.uppercased() {
            note(.type, from: start)
        }
        return word
    }

    // MARK: Commands

    mutating func readShell(_ language: String) {
        let isSession = ["console", "terminal", "shellsession", "shell-session"].contains(language) || (0..<units.count).contains { ($0 == 0 || units[$0 - 1] == 10) && isPrompt(at: $0) }
        let keywords: Set<String> = ["if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until", "case", "esac", "function", "select", "time"]
        let isDocker = language.hasPrefix("docker")
        var isCommand = true
        while at < units.count {
            let unit = units[at]
            let isLineStart = at == 0 || units[at - 1] == 10
            if isLineStart {
                if isPrompt(at: at) {
                    note(.sign, from: at, to: at + 1)
                    at += 1
                    isCommand = true
                    continue
                }
                if isSession, unit != 10, !wasContinued(before: at) {
                    let start = at
                    at = lineEnd(from: at)
                    note(.output, from: start)
                    continue
                }
                if !wasContinued(before: at) { isCommand = true }
            }
            if unit.isSpace {
                at += 1
                continue
            }
            switch unit {
            case 35 where at == 0 || units[at - 1].isSpace:
                let start = at
                at = lineEnd(from: at)
                note(.note, from: start)
            case 34, 39:
                quoted(unit, to: units.count, isLong: true)
                isCommand = false
            case 36:
                let start = at
                at += 1
                if peek() == 40 {
                    at += 1
                    note(.sign, from: start)
                    isCommand = true
                } else {
                    if peek() == 123 { while at < units.count, units[at] != 125, units[at] != 10 { at += 1 } }
                    while at < units.count, units[at].isWord || units[at] == 125 { at += 1 }
                    note(.variable, from: start)
                    isCommand = false
                }
            case 124, 38, 59, 40, 41, 60, 62, 92, 96:
                note(.sign, from: at, to: at + 1)
                if [124, 38, 59, 40, 96].contains(unit) { isCommand = true }
                at += 1
            default:
                let start = at
                while at < units.count, !units[at].isSpace, ![124, 38, 59, 40, 41, 60, 62, 34, 39, 96, 36].contains(units[at]) { at += 1 }
                guard at > start else {
                    at += 1
                    continue
                }
                let word = word(from: start, to: at)
                if unit == 45, word.count > 1 {
                    // `--name=value`: only the name is the flag.
                    note(.property, from: start, to: units[start..<at].firstIndex(of: 61) ?? at)
                } else if isDocker, isCommand, word.count > 1, word == word.uppercased() {
                    note(.keyword, from: start)
                    isCommand = ["RUN", "CMD", "ENTRYPOINT"].contains(word)
                } else if isCommand, let equal = units[start..<at].firstIndex(of: 61), equal > start, units[start..<equal].allSatisfy(\.isWord) {
                    note(.variable, from: start, to: equal)
                } else if isCommand, keywords.contains(word) {
                    note(.keyword, from: start)
                    isCommand = !["for", "case", "in", "function"].contains(word)
                } else if isCommand {
                    note(.name, from: start)
                    isCommand = word == "sudo" || word == "exec"
                }
            }
        }
    }

    private func isPrompt(at place: Int) -> Bool { place + 1 < units.count && [36, 37, 10095].contains(units[place]) && units[place + 1] == 32 }

    /// Whether the line above ended in a backslash.
    private func wasContinued(before place: Int) -> Bool { place > 1 && units[place - 1] == 10 && units[place - 2] == 92 }

    // MARK: Values

    mutating func readJSON() {
        while at < units.count {
            let unit = units[at]
            switch unit {
            case 34:
                let start = at
                quoted(34, to: units.count)
                var next = at
                while next < units.count, units[next].isSpace { next += 1 }
                if next < units.count, units[next] == 58 {
                    tokens.removeLast()
                    note(.property, from: start)
                }
            case 47 where peek(1) == 47:
                let start = at
                at = lineEnd(from: at)
                note(.note, from: start)
            case 45, 48...57:
                let start = at
                at += 1
                while at < units.count, units[at].isWord || [43, 45, 46].contains(units[at]) { at += 1 }
                note(.number, from: start)
            case _ where unit.isLetter:
                let start = at
                while at < units.count, units[at].isWord { at += 1 }
                note(.number, from: start)
            default:
                if !unit.isSpace, unit < 128 { note(.sign, from: at, to: at + 1) }
                at += 1
            }
        }
    }

    /// Lines of names and values: YAML with a colon between them, TOML and its like with an equals sign.
    mutating func readKeys(until sign: Character) {
        let sign = sign.utf16.first ?? 58
        while at < units.count {
            let end = lineEnd(from: at)
            while at < end, units[at].isSpace { at += 1 }
            while sign == 58, at + 1 < end, units[at] == 45, units[at + 1] == 32 {
                note(.sign, from: at, to: at + 1)
                at += 2
                while at < end, units[at].isSpace { at += 1 }
            }
            guard at < end else {
                at = end + 1
                continue
            }
            if units[at] == 35 || units[at] == 59 && sign == 61 {
                note(.note, from: at, to: end)
            } else if units[at] == 91, sign == 61 {
                note(.type, from: at, to: end)
            } else {
                var mark = at
                var quote: UInt16 = 0
                while mark < end {
                    if quote == 0, units[mark] == sign, sign == 61 || mark + 1 == end || units[mark + 1].isSpace { break }
                    if units[mark] == 34 || units[mark] == 39 { quote = quote == 0 ? units[mark] : quote == units[mark] ? 0 : quote }
                    mark += 1
                }
                if mark < end {
                    var last = mark
                    while last > at, units[last - 1].isSpace { last -= 1 }
                    note(.property, from: at, to: last)
                    note(.sign, from: mark, to: mark + 1)
                    at = mark + 1
                }
                value(to: end)
            }
            at = end + 1
        }
    }

    /// What stands after a name: words in quotes, a number, or a note after it.
    private mutating func value(to end: Int) {
        while at < end {
            let unit = units[at]
            if unit == 35, units[at - 1].isSpace {
                note(.note, from: at, to: end)
                at = end
            } else if unit == 34 || unit == 39 {
                quoted(unit, to: end)
            } else if unit.isDigit, at == 0 || !units[at - 1].isWord && units[at - 1] != 45 {
                let start = at
                while at < end, !units[at].isSpace, ![44, 93, 125].contains(units[at]) { at += 1 }
                // A version or a date is as much a number as a count is. An address or a name isn't.
                if units[start..<at].allSatisfy({ $0.isWord || [46, 45, 58, 37].contains($0) }) { note(.number, from: start) }
            } else if unit.isLetter, at == 0 || !units[at - 1].isWord {
                let start = at
                while at < end, units[at].isWord { at += 1 }
                if ["true", "false", "null", "yes", "no", "on", "off"].contains(word(from: start, to: at).lowercased()), at == end || !units[at].isWord && units[at] != 45 && units[at] != 47 && units[at] != 46 { note(.number, from: start) }
            } else {
                if [123, 125, 91, 93, 44].contains(unit) { note(.sign, from: at, to: at + 1) }
                at += 1
            }
        }
    }

    // MARK: Pages

    mutating func readPage() {
        while at < units.count {
            guard units[at] == 60 else {
                at += 1
                continue
            }
            let start = at
            if begins(with: "<!--", at: at) {
                while at < units.count, !begins(with: "-->", at: at) { at += 1 }
                at = min(units.count, at + 3)
                note(.note, from: start)
                continue
            }
            at += 1
            while at < units.count, units[at] == 47 || units[at] == 33 || units[at] == 63 { at += 1 }
            let nameStart = at
            while at < units.count, units[at].isWord || units[at] == 45 || units[at] == 58 { at += 1 }
            guard at > nameStart else { continue }
            let name = word(from: nameStart, to: at).lowercased()
            let isEnd = units[start + 1] == 47
            note(.tag, from: start)
            while at < units.count, units[at] != 62 {
                let unit = units[at]
                if unit == 34 || unit == 39 {
                    quoted(unit, to: units.count, isLong: true)
                } else if unit.isLetter || unit == 64 || unit == 58 {
                    let start = at
                    while at < units.count, units[at].isWord || [45, 58, 46, 64].contains(units[at]) { at += 1 }
                    note(.property, from: start)
                } else {
                    if unit == 61 { note(.sign, from: at, to: at + 1) }
                    at += 1
                }
            }
            let isClosed = at > 0 && peek(-1) == 47
            if at < units.count {
                note(.tag, from: isClosed ? at - 1 : at, to: at + 1)
                at += 1
            }
            guard !isEnd, !isClosed, name == "style" || name == "script" else { continue }
            var end = at
            while end < units.count, !begins(with: "</\(name)", at: end) { end += 1 }
            if name == "style" { readStyle(to: end) } else { read(Grammar.of("js"), to: end) }
        }
    }

    mutating func readStyle(to end: Int) {
        while at < end {
            let unit = units[at]
            if unit.isSpace {
                at += 1
            } else if begins(with: "/*", at: at) || begins(with: "//", at: at) {
                let start = at
                if units[at + 1] == 47 {
                    at = min(end, lineEnd(from: at))
                } else {
                    while at < end, !begins(with: "*/", at: at) || at == start { at += 1 }
                    at = min(end, at + 2)
                }
                note(.note, from: start)
            } else if unit == 123 || unit == 125 || unit == 59 {
                note(.sign, from: at, to: at + 1)
                at += 1
            } else {
                // Up to a brace, it says what is styled. Up to a semicolon, how.
                let stop = units[at..<end].firstIndex { $0 == 123 || $0 == 125 || $0 == 59 } ?? end
                if unit == 64 {
                    let start = at
                    while at < stop, units[at].isWord || units[at] == 45 || units[at] == 64 { at += 1 }
                    note(.keyword, from: start)
                    styled(to: stop)
                } else if stop < end, units[stop] == 123 {
                    var last = stop
                    while last > at, units[last - 1].isSpace { last -= 1 }
                    note(.tag, from: at, to: last)
                    at = stop
                } else {
                    let colon = units[at..<stop].firstIndex(of: 58) ?? stop
                    note(.property, from: at, to: colon)
                    if colon < stop { note(.sign, from: colon, to: colon + 1) }
                    at = min(stop, colon + 1)
                    styled(to: stop)
                }
            }
        }
    }

    /// The value of a style: numbers with their units, colors, and what is called.
    private mutating func styled(to end: Int) {
        while at < end {
            let unit = units[at]
            let start = at
            if unit == 34 || unit == 39 {
                quoted(unit, to: end)
            } else if unit == 35 {
                at += 1
                while at < end, units[at].isWord { at += 1 }
                note(.number, from: start)
            } else if unit.isDigit || unit == 46 && peek(1).isDigit {
                while at < end, units[at].isWord || units[at] == 46 || units[at] == 37 { at += 1 }
                note(.number, from: start)
            } else if unit.isLetter || unit == 45 || unit == 33 || unit == 36 {
                at += 1
                while at < end, units[at].isWord || units[at] == 45 { at += 1 }
                if at < end, units[at] == 40 { note(.name, from: start) }
                if begins(with: "--", at: start) || unit == 36 { note(.variable, from: start) }
                if unit == 33 { note(.keyword, from: start) }
            } else {
                at += 1
            }
        }
    }

    // MARK: Changes

    mutating func readChange() {
        while at < units.count {
            let end = lineEnd(from: at)
            if ["+++", "---", "diff ", "index ", "new file", "deleted file", "similarity", "rename "].contains(where: { begins(with: $0, at: at) }) {
                note(.note, from: at, to: end)
            } else if begins(with: "@@", at: at) {
                note(.place, from: at, to: end)
            } else if units[at] == 43 {
                note(.added, from: at, to: end)
            } else if units[at] == 45 {
                note(.removed, from: at, to: end)
            }
            at = end + 1
        }
    }
}

extension UInt16 {
    fileprivate var isSpace: Bool { self == 32 || self == 9 || self == 10 || self == 13 }
    fileprivate var isDigit: Bool { (48...57).contains(self) }
    fileprivate var isUpper: Bool { (65...90).contains(self) }
    /// A letter that a name may begin with. Letters of other scripts count, as they do in most languages.
    fileprivate var isLetter: Bool { (97...122).contains(self) || isUpper || self == 95 || self >= 0xC0 }
    fileprivate var isWord: Bool { isLetter || isDigit }
}
