import Foundation
import Testing
import StarfenDemo
import StarfenKit

@Suite struct CodeTests {
    /// What was found, as its words: "keyword let", in the order it stands in the code.
    private func found(_ text: String, _ language: String, _ kinds: Set<Code.Kind>) -> [String] {
        Code.tokens(of: text, language: language).filter { kinds.contains($0.kind) }.map { "\($0.kind) \((text as NSString).substring(with: $0.range))" }
    }

    @Test(arguments: [
        ("swift", "let a = \"b // c\" // d", ["keyword let", "text \"b // c\"", "note // d"]),
        ("swift", "@State var on = true", ["variable @State", "keyword var", "number true"]),
        ("js", "const pins = names.map((name, i) => pin(name, 40 + i))", ["keyword const", "name map", "name pin", "number 40"]),
        ("ts", "`a ${b}\nc` /* d\ne */", ["text `a ${b}\nc`", "note /* d\ne */"]),
        ("python", "def go(a):  # b\n    return f\"{a}\"", ["keyword def", "name go", "note # b", "keyword return", "text f", "text \"{a}\""]),
        ("rust", "fn a<'b>(c: &'b str) { println!(\"d\") }", ["keyword fn", "name a", "variable 'b", "variable 'b", "name println", "text \"d\""]),
        ("sql", "select a from b -- c", ["keyword select", "keyword from", "note -- c"]),
        ("go", "type Pin struct { x int }", ["keyword type", "type Pin", "keyword struct"]),
    ])
    func eachLanguageHasItsWords(language: String, text: String, words: [String]) {
        #expect(found(text, language, [.keyword, .name, .type, .text, .number, .note, .variable]) == words)
    }

    @Test func aCommandIsToldFromItsFlagsAndItsNotes() {
        #expect(found("npm run dev --port=4321 | head -3  # the page", "sh", [.name, .property, .note]) == [
            "name npm", "property --port", "name head", "property -3", "note # the page",
        ])
        #expect(found("A=1 sudo rm \"$B\" && cd $C", "bash", [.variable, .name, .text]) == ["variable A", "name sudo", "name rm", "text \"$B\"", "name cd", "variable $C"])
        // Where a line begins with a prompt, the others are what was printed.
        #expect(found("$ ls \\\n  -l\nmap.html", "sh", [.name, .property, .output]) == ["name ls", "property -l", "output map.html"])
    }

    @Test func namesAreToldFromTheirValues() {
        #expect(found("{\"a\": \"b\", \"c\": [1.5, null]}", "json", [.property, .text, .number]) == ["property \"a\"", "text \"b\"", "property \"c\"", "number 1.5", "number null"])
        #expect(found("a: 1 # b\nc:\n  - \"d\"\n  - e: false", "yaml", [.property, .text, .number, .note]) == ["property a", "number 1", "note # b", "property c", "text \"d\"", "property e", "number false"])
        #expect(found("[a.b]\nc = \"d=e\"\n# f", "toml", [.type, .property, .text, .note]) == ["type [a.b]", "property c", "text \"d=e\"", "note # f"])
    }

    @Test func aPageHasTagsAndWhatIsInThem() {
        #expect(found("<a href=\"b\">c</a><!-- d -->", "html", [.tag, .property, .text, .note]) == ["tag <a", "property href", "text \"b\"", "tag >", "tag </a", "tag >", "note <!-- d -->"])
        #expect(found("<style>a { b: 1px }</style>", "html", [.property, .number]) == ["property b", "number 1px"])
        #expect(found("return <Pin at={40} />", "jsx", [.keyword, .tag, .property, .number]) == ["keyword return", "tag <Pin", "property at", "number 40", "tag />"])
        #expect(found(".pin:hover { color: #fff; width: calc(1px) }", "css", [.tag, .property, .number, .name]) == ["tag .pin:hover", "property color", "number #fff", "property width", "name calc", "number 1px"])
    }

    @Test func aChangeSaysWhatCameAndWhatWent() {
        #expect(found("--- a\n+++ b\n@@ -1 +1 @@\n-c\n+d\n e", "diff", [.note, .place, .added, .removed]) == ["note --- a", "note +++ b", "place @@ -1 +1 @@", "removed -c", "added +d"])
    }

    @Test func plainWordsStayPlain() {
        #expect(Code.tokens(of: "let it be", language: "text").isEmpty)
        #expect(Code.tokens(of: "let it be", language: "").isEmpty)
        #expect(Code.tokens(of: String(repeating: "let a\n", count: 20_000), language: "swift").isEmpty)
    }

    /// Code that nobody named is still told by how it begins.
    @Test func codeWithoutANameIsGuessed() {
        #expect(found("curl -s https://example.test", "", [.name, .property]) == ["name curl", "property -s"])
        #expect(found("{\"a\": 1}", "", [.property]) == ["property \"a\""])
        #expect(found("<p>a</p>", "", [.tag]).first == "tag <p")
    }

    /// Whatever it is given, even half of something, every token lies in the text and none before the last one.
    @Test func halfWrittenCodeIsNoTrouble() throws {
        let demo = try DemoWorld.load()
        let samples = [
            "swift": "func a() { \"\"\"\nb\n\"\"\" }", "js": "`a\\", "python": "'''a", "rust": "'a", "sh": "${a \"b", "json": "{\"a\": \"b\\", "yaml": "a: 'b",
            "toml": "a = \"b", "html": "<a b=\"c", "css": "a { b: c", "jsx": "<a b={", "diff": "@@", "sql": "'a", "": demo.command, "unknown": "/* a",
        ]
        for (language, text) in samples {
            for length in 0...text.utf16.count {
                let part = String(decoding: Array(text.utf16.prefix(length)), as: UTF16.self)
                var end = 0
                for token in Code.tokens(of: part, language: language) {
                    #expect(token.range.location >= end && token.range.length > 0 && NSMaxRange(token.range) <= part.utf16.count, "\(language) \(part)")
                    end = NSMaxRange(token.range)
                }
            }
        }
    }

    @Test(arguments: [
        ("site/map.html", "html"), ("Server.RS", "rs"), ("app.cjs", "js"), ("Dockerfile", "dockerfile"), ("shop/.env.local", "env"), ("Cargo.lock", "toml"),
        ("Hotels.csv", "text"), ("README", "text"), (".gitignore", "text"), ("", "text"),
    ])
    func aFileTellsItsLanguageByItsName(file: String, language: String) {
        #expect(Code.language(of: file) == language)
    }

    @Test(arguments: [("js", "JavaScript"), ("sh", "Shell"), ("YAML", "YAML"), ("swift", "Swift"), ("text", ""), ("", "")])
    func aLanguageIsCalledByItsName(language: String, title: String) {
        #expect(Code.title(of: language) == title)
    }
}
