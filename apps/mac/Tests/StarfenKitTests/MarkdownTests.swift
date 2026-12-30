import Foundation
import Testing
import StarfenDemo
import StarfenKit

private typealias Block = Markdown.Block
private typealias Item = Markdown.Item
private typealias Span = Markdown.Span

private func said(_ text: String) -> Block { .paragraph([Span(text)]) }
private func point(_ text: String, _ mark: Item.Mark = .point, _ more: Block...) -> Item { Item(mark, [said(text)] + more) }
private func code(_ language: String, _ text: String, name: String = "") -> Block { .code(language: language, name: name, text: text) }

@Suite struct MarkdownTests {
    let scenario: Scenario
    let command: String

    init() throws {
        let demo = try DemoWorld.load()
        scenario = demo.scenario
        command = demo.command
    }

    @Test func wordsAreAParagraphWithTheirLineBreaks() {
        let news = scenario["work.news"]
        #expect(Markdown.blocks(of: news) == [said(news)])
        #expect(Markdown.blocks(of: "one\ntwo\n\nthree") == [said("one\ntwo"), said("three")])
        #expect(Markdown.blocks(of: "one  \r\ntwo\\\nthree") == [said("one\ntwo\nthree")])
        #expect(Markdown.blocks(of: "").isEmpty)
        #expect(Markdown.blocks(of: "\n\n  \n").isEmpty)
    }

    @Test func aBreakThatOnlyKeepsLinesShortIsASpace() {
        let long = "This line is as long as those of a text that breaks each of them at a"
        #expect(Markdown.blocks(of: "\(long)\ncertain width.") == [said("\(long) certain width.")])
        // Where a sentence ends, or a new one begins, the break is meant.
        #expect(Markdown.blocks(of: "\(long).\nit goes on") == [said("\(long).\nit goes on")])
        #expect(Markdown.blocks(of: "\(long)\nNext") == [said("\(long)\nNext")])
        #expect(Markdown.blocks(of: "short\nlines") == [said("short\nlines")])
        let wide = Wide.letters(36)
        #expect(Markdown.blocks(of: "\(wide)\n\(Wide.letter)") == [said("\(wide)\(Wide.letter)")])
    }

    @Test func headingsSayHowDeepTheyAre() {
        let title = scenario["work.title"]
        #expect(Markdown.blocks(of: "# \(title)\n### \(title) ###\n#\(title)") == [
            .heading(1, [Span(title)]), .heading(3, [Span(title)]), said("#\(title)"),
        ])
        #expect(Markdown.blocks(of: "####### seven") == [said("####### seven")])
    }

    // MARK: Lists

    @Test func aListKeepsItsNumbersItsTicksAndItsDepth() {
        let text = "- one\n    - two\n    - three\n        - four\n- five\n\n1. first\n2) second\n\n- [ ] open\n- [x] done"
        let four = Block.list([point("four")], isLoose: false)
        let inside = Block.list([point("two"), point("three", .point, four)], isLoose: false)
        #expect(Markdown.blocks(of: text) == [
            .list([point("one", .point, inside), point("five")], isLoose: false),
            .list([point("first", .number(1)), point("second", .number(2))], isLoose: false),
            .list([point("open", .toDo(isDone: false)), point("done", .toDo(isDone: true))], isLoose: false),
        ])
    }

    @Test func whatIsSetInBelongsToThePointAboveIt() {
        // As agents write their steps: an empty line, words, and code, all under one number.
        let text = "1. first\n\n   more\n\n   ```sh\n   \(command)\n     deep\n   ```\n\n2. second"
        #expect(Markdown.blocks(of: text) == [.list([
            point("first", .number(1), said("more"), code("sh", "\(command)\n  deep")),
            point("second", .number(2)),
        ], isLoose: true)])
        #expect(Markdown.blocks(of: "- one\n  and more\nafter") == [.list([point("one\nand more")], isLoose: false), said("after")])
    }

    @Test func aListInAListStaysThereAfterAnEmptyLine() {
        let inside = Block.list([point("a"), point("b")], isLoose: false)
        #expect(Markdown.blocks(of: "1. one\n\n   - a\n   - b\n\n2. two") == [
            .list([point("one", .number(1), inside), point("two", .number(2))], isLoose: true),
        ])
        // Two spaces are enough, though the number above is wider.
        #expect(Markdown.blocks(of: "1. one\n  - a\n  - b\n2. two") == [
            .list([point("one", .number(1), inside), point("two", .number(2))], isLoose: false),
        ])
    }

    @Test func whatLooksLikeAListButIsNot() {
        #expect(Markdown.blocks(of: "-not a point") == [said("-not a point")])
        #expect(Markdown.blocks(of: "2026. A year") == [.list([point("A year", .number(2026))], isLoose: false)])
        #expect(Markdown.blocks(of: "It was in\n2026. A year") == [said("It was in\n2026. A year")])
        #expect(Markdown.blocks(of: "1234567890. too long") == [said("1234567890. too long")])
        #expect(Markdown.blocks(of: "*soft* words") == [.paragraph([Span("soft", .emphasis), Span(" words")])])
    }

    // MARK: Code

    @Test func codeIsKeptAsItIs() {
        let text = "Run it:\n```sh\n$ \(command)\n\n# not a heading\n\tset in\n```\nDone."
        #expect(Markdown.blocks(of: text) == [said("Run it:"), code("sh", "$ \(command)\n\n# not a heading\n\tset in"), said("Done.")])
        #expect(Markdown.blocks(of: "~~~\n```\n~~~") == [code("", "```")])
        #expect(Markdown.blocks(of: "Then:\n\n    one\n      two\n\nend") == [said("Then:"), code("", "one\n  two"), said("end")])
    }

    @Test func codeMayNameItsFile() {
        let path = scenario["files.page"]
        for opening in ["ts title=\"\(path)\"", "ts:\(path)", "ts file=\(path)"] {
            #expect(Markdown.blocks(of: "```\(opening)\na\n```") == [code("ts", "a", name: path)])
        }
        let end = path.split(separator: ".").last.map(String.init) ?? ""
        #expect(Markdown.blocks(of: "```\(path)\na\n```") == [code(end, "a", name: path)])
    }

    @Test func codeThatIsStillWrittenRunsToTheEnd() {
        #expect(Markdown.blocks(of: "```swift\nlet a = 1\n- b") == [code("swift", "let a = 1\n- b")])
        #expect(Markdown.blocks(of: "```") == [code("", "")])
        #expect(Markdown.blocks(of: "a ```b``` c") == [.paragraph([Span("a "), Span("b", .code), Span(" c")])])
    }

    // MARK: Tables, quotes and rules

    @Test func aTableHasAHeadAndRowsAsWideAsIt() {
        let text = "| File | Lines |\n|---|--:|\n| a.md | 4 |\n| b \\| c |\nafter"
        #expect(Markdown.blocks(of: text) == [
            .table(.init(head: [[Span("File")], [Span("Lines")]], rows: [[[Span("a.md")], [Span("4")]], [[Span("b | c")], []]], sides: [.leading, .trailing])),
            said("after"),
        ])
        guard case .table(let table) = Markdown.blocks(of: "| a | b | c |\n|:--|:-:|\n| **1** | x<br>y | 3 |").first else { return #expect(Bool(false)) }
        #expect(table.sides == [.leading, .center, .leading])
        #expect(table.rows == [[[Span("1", .strong)], [Span("x\ny")], [Span("3")]]])
        #expect(Markdown.blocks(of: "a | b") == [said("a | b")])
    }

    @Test func quotesAndRules() {
        #expect(Markdown.blocks(of: "> one\n>two\n\n---\n* * *\n--") == [.quote([said("one\ntwo")]), .rule, .rule, said("--")])
        #expect(Markdown.blocks(of: "> - a\n> ```\n> b\n> ```") == [.quote([.list([point("a")], isLoose: false), code("", "b")])])
        #expect(Markdown.blocks(of: "> [!NOTE]\n> one") == [.quote([.paragraph([Span("Note", .strong)]), said("one")])])
    }

    // MARK: Words

    @Test(arguments: [
        ("**strong** and *soft*", [Span("strong", .strong), Span(" and "), Span("soft", .emphasis)]),
        ("***both***", [Span("both", [.strong, .emphasis])]),
        ("**a *b* c**", [Span("a ", .strong), Span("b", [.strong, .emphasis]), Span(" c", .strong)]),
        ("~~old~~ new, 3~5", [Span("old", .struck), Span(" new, 3~5")]),
        ("`a ** b` and ``c ` d``", [Span("a ** b", .code), Span(" and "), Span("c ` d", .code)]),
        ("2 * 3 * 4 and snake_case_name", [Span("2 * 3 * 4 and snake_case_name")]),
        (#"\*not\* \`so\`"#, [Span("*not* `so`")]),
        ("a &amp; b &lt;c&gt; &#8594;", [Span("a & b <c> →")]),
        ("one<br>two<br/>three", [Span("one\ntwo\nthree")]),
        ("press <kbd>esc</kbd>", [Span("press "), Span("esc", .key)]),
        ("a List<T> of <b>b</b>", [Span("a List<T> of "), Span("b", .strong)]),
    ])
    private func marksInALine(text: String, spans: [Span]) {
        #expect(Markdown.blocks(of: text) == [.paragraph(spans)])
    }

    /// By the letter of the rules, a star between a wide letter and its sign marks nothing.
    @Test(arguments: [
        ("**\(Wide.letter)\(Wide.colon)**\(Wide.letter)", [Span(Wide.letter + Wide.colon, .strong), Span(Wide.letter)]),
        ("\(Wide.letter)**\(Wide.open)\(Wide.letter)\(Wide.close)**\(Wide.letter)", [Span(Wide.letter), Span(Wide.open + Wide.letter + Wide.close, .strong), Span(Wide.letter)]),
        ("**A:**\(Wide.letter)", [Span("A:", .strong), Span(Wide.letter)]),
        ("*\(Wide.letter)\(Wide.colon)*\(Wide.letter)", [Span(Wide.letter + Wide.colon, .emphasis), Span(Wide.letter)]),
        ("\(Wide.letter)`code`\(Wide.letter)", [Span(Wide.letter), Span("code", .code), Span(Wide.letter)]),
        ("\(Wide.letter)**1.5 \(Wide.letter)**\(Wide.colon)\(Wide.letter)", [Span(Wide.letter), Span("1.5 " + Wide.letter, .strong), Span(Wide.colon + Wide.letter)]),
    ])
    private func wideLettersNeedNoSpacesAroundMarks(text: String, spans: [Span]) {
        #expect(Markdown.blocks(of: text) == [.paragraph(spans)])
    }

    @Test func linksHaveTheirWordsAndTheirAddress() {
        let page = "https://example.test/a_(b)"
        #expect(Markdown.blocks(of: "See [the **map**](\(page) \"title\").") == [.paragraph([
            Span("See "), Span("the ", link: page), Span("map", .strong, link: page), Span("."),
        ])])
        #expect(Markdown.blocks(of: "![a picture](b.png) [no link] [x]") == [.paragraph([Span("a picture", link: "b.png"), Span(" [no link] [x]")])])
        #expect(Markdown.blocks(of: "<\(page)>") == [.paragraph([Span(page, link: page)])])
        #expect(Markdown.blocks(of: "<a href=\"\(page)\">there</a>") == [.paragraph([Span("there", link: page)])])
    }

    @Test func anAddressInTheWordsEndsWhereItEnds() {
        let page = "https://example.test/a?b=1&c=2"
        for (before, after) in [(Wide.letter + " ", Wide.colon + Wide.letter), ("", Wide.stop), ("(", ")"), ("at ", "."), ("**", "**")] {
            guard case .paragraph(let spans) = Markdown.blocks(of: before + page + after).first else { return #expect(Bool(false)) }
            #expect(spans.first { $0.link != nil }.map { [$0.text, $0.link] } == [page, page], "\(before)…\(after)")
        }
        #expect(Markdown.blocks(of: "www.example.test") == [.paragraph([Span("www.example.test", link: "https://www.example.test")])])
        #expect(Markdown.blocks(of: "ahttps://b") == [said("ahttps://b")])
        // The words of a link can be its address.
        let here = "http://localhost:4500"
        #expect(Markdown.blocks(of: "[\(here)](\(here))") == [.paragraph([Span(here, link: here)])])
    }

    // MARK: While it is written

    /// Whatever comes in at the end, no sign flashes up before the words it marks are there.
    @Test(arguments: [
        ("so **stro", [Span("so "), Span("stro", .strong)]), ("so **strong*", [Span("so "), Span("strong", .strong)]),
        ("so **", [Span("so")]), ("so *", [Span("so")]), ("so `co", [Span("so "), Span("co", .code)]), ("so `", [Span("so")]),
        ("~~ol", [Span("ol", .struck)]), ("the [ma", [Span("the ma")]), ("the [map]", [Span("the map")]),
        ("the [map](https://exa", [Span("the map")]), ("2 * 3 = 6", [Span("2 * 3 = 6")]), ("5*3 is", [Span("5*3 is")]),
    ])
    private func openMarksGoOnToTheEnd(text: String, spans: [Span]) {
        #expect(Markdown.blocks(of: text, beingWritten: true) == [.paragraph(spans)])
    }

    @Test func theFirstSignsOfABlockAreNotShown() {
        for sign in ["#", "##", "`", "``", "--", "**", ">", "|", "~~"] {
            #expect(Markdown.blocks(of: "one\n\(sign)", beingWritten: true) == [said("one")], "\(sign)")
        }
        let head = Block.table(.init(head: [[Span("a")], [Span("b")]], rows: [], sides: [.leading, .leading]))
        for text in ["| a | b", "| a | b |", "| a | b |\n|--", "| a | b |\n|---|---|"] {
            #expect(Markdown.blocks(of: text, beingWritten: true) == [head], "\(text)")
        }
        // Only the last paragraph is being written: what stands open before it was meant so.
        #expect(Markdown.blocks(of: "a **b\n\nc", beingWritten: true) == [said("a **b"), said("c")])
    }

    /// However much of it is there, a text that grows reads the same as one that is read at once.
    @Test func aGrowingTextReadsAsTheWholeOfIt() {
        let (news, title) = (scenario["work.news"], scenario["work.title"])
        let parts = [
            "\(news)\n| not a table\nafter all", "# \(title)\n\(news)", "- one **two**\n  - three\n\n  more\n- four\n1", "1. one\n2. two\n\n- three",
            "> \(news)\n> - one\n\nend", "| a | b |\n|---|:-:|\n| 1 | `2` |\nend", "```sh\n\(command)\n\n# no title\n```", "    set in\n\n    \(command)",
            "***\n<!-- not\n\nshown -->", "\(Wide.letters(2))\n\(Wide.letters(2)) [map](https://example.test)",
        ]
        let neverClosed = "\n\n~~~\nnever closed\n\n- so not a list"
        for text in [parts.joined(separator: "\n\n") + neverClosed, parts.reversed().joined(separator: "\n"), parts.joined(separator: "\r\n")] {
            var growing = Markdown.Growing()
            for end in text.indices {
                let soFar = String(text[..<end])
                let goesOn = growing.take(soFar)
                let whole = Markdown.blocks(of: soFar, beingWritten: true)
                guard goesOn, growing.settled + growing.open == whole else {
                    Issue.record("differs after \(soFar.suffix(60))")
                    return
                }
            }
            #expect(growing.settled.count > 6 || text.contains("\r\n"))
        }
        // What isn't the same text any more is read anew.
        var growing = Markdown.Growing()
        growing.take("one\n\ntwo\n\nthree")
        #expect(growing.settled == [said("one")])
        let goesOn = growing.take("two")
        #expect(!goesOn)
        #expect(growing.settled.isEmpty && growing.open == [said("two")])
    }

    // MARK: What a person typed

    @Test func onlyCodeAndLinksAreMarkedInWhatAPersonTyped() {
        #expect(Markdown.typed("# a *b* `c`\n- d\n\n```sh\n\(command)\n```\nend") == [
            .paragraph([Span("# a *b* "), Span("c", .code), Span("\n- d")]), code("sh", command), said("end"),
        ])
        // Three backticks that nobody closed are just that.
        #expect(Markdown.typed("```\na") == [said("```\na")])
        #expect(Markdown.typed("  a\n  b") == [said("  a\n  b")])
    }

    // MARK: Without its marks

    @Test(arguments: [
        ("**Done.** See `map.html`.", "Done. See map.html."),
        ("## Title\n- one\n- [x] two", "Title\none\ntwo"),
        ("A [link](https://example.test/a) and ![a picture](b.png)", "A link and a picture"),
        ("2 * 3 * 4 and snake_case_name", "2 * 3 * 4 and snake_case_name"),
        ("*so* _it_ goes", "so it goes"),
        ("```sh\nls\n```", "ls"),
        ("**\(Wide.letter)\(Wide.colon)**\(Wide.letter)", Wide.letter + Wide.colon + Wide.letter),
    ])
    func aPlainLineHasNoMarks(text: String, plain: String) {
        #expect(text.plain == plain)
    }

    @Test func aBriefAnswerIsOnePlainSentence() {
        #expect("**Both pages are built.**\nThe rest follows.".brief == "Both pages are built.")
        #expect("**Both pages are built.**\n\n- The rest `follows`.".gist == "Both pages are built. The rest follows.")
    }
}
