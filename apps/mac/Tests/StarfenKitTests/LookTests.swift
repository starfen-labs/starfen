import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// How the Personal Agent draws itself, and what the app keeps of that.
@Suite struct LookTests {
    let demo: DemoWorld
    let now = Date(timeIntervalSince1970: 1_798_048_000)

    init() throws {
        demo = try DemoWorld.load()
    }

    /// A picture of one circle, with something more in it or around it.
    private func picture(_ inside: String = "", root: String = "viewBox=\"0 0 100 100\"") -> String {
        "<svg xmlns=\"http://www.w3.org/2000/svg\" \(root)><circle cx=\"50\" cy=\"50\" r=\"40\" fill=\"orange\"/>\(inside)</svg>"
    }

    @Test func whatIsDrawnIsKept() throws {
        let cleaned = try Look.clean(demo.scenario["agent.look"])
        #expect(cleaned.left.isEmpty)
        #expect(cleaned.svg.hasPrefix("<svg class=\"\" viewBox=\"0 0 100 100\">"))
        #expect(cleaned.svg.contains("@keyframes nod") && cleaned.svg.contains("<ellipse class=\"eye\" cx=\"36\" cy=\"54\" fill=\"#1c1917\" rx=\"4\" ry=\"5.5\"></ellipse>"))
        #expect(cleaned.svg.hasSuffix("</svg>"))
        // Cleaning what is clean changes nothing.
        #expect(try Look.clean(cleaned.svg).svg == cleaned.svg)
    }

    @Test func aPictureIsTakenOutOfWhatIsWrittenAroundIt() throws {
        let wrapped = "Here it is:\n```svg\n<?xml version=\"1.0\"?>\n\(picture())\n```\n"
        #expect(try Look.clean(wrapped).svg == Look.clean(picture()).svg)
    }

    @Test(arguments: [
        ("<script>alert(1)</script>", "script", "alert"),
        ("<foreignObject><div>hi</div></foreignObject>", "foreignObject", "div"),
        ("<image href=\"https://evil.example/a.png\" width=\"9\" height=\"9\"/>", "image", "evil"),
        ("<a href=\"https://evil.example/\"><rect width=\"9\" height=\"9\"/></a>", "a", "evil"),
        ("<rect width=\"9\" height=\"9\" onclick=\"alert(1)\"/>", "onclick", "alert"),
        ("<use href=\"https://evil.example/a.svg#b\"/>", "href", "evil"),
        ("<use xlink:href=\"//evil.example/a.svg#b\"/>", "xlink:href", "evil"),
        ("<rect width=\"9\" height=\"9\" fill=\"url(https://evil.example/a.svg#b)\"/>", "fill", "evil"),
        ("<rect width=\"9\" height=\"9\" style=\"fill: url('https://evil.example/a')\"/>", "", "evil"),
        ("<rect width=\"9\" height=\"9\"><set attributeName=\"xlink:href\" to=\"javascript:alert(1)\"/></rect>", "set", "javascript"),
        ("<rect width=\"9\" height=\"9\"><animate attributeName=\"fill\" values=\"red;url( 'javascript:alert(1)' )\"/></rect>", "values", "javascript"),
        ("<style>@import url(https://evil.example/a.css); circle { fill: red }</style>", "", "evil"),
        // What is left around something that went spells nothing new.
        ("<style>circle { fill: urldata:(//evil.example/a.png) }</style>", "", "url("),
        ("<style>@im@import;port \"//evil.example/a.css\";</style>", "", "@import"),
        // An escape that would spell `url` is no escape any more, and what it named is no address.
        ("<style>circle { background: u\\72l(https://evil.example/a.png) }</style>", "", "\\"),
        ("<style>circle { background: u\\72l(https://evil.example/a.png) }</style>", "", "://"),
        ("<style>/* a */ circle { fill: url(  \"https://evil.example/a\" ) } /* b</style>", "", "evil"),
        ("<feImage href=\"https://evil.example/a.png\"/>", "feImage", "evil"),
        ("<iframe src=\"https://evil.example/\"/>", "iframe", "evil"),
    ])
    func whatRunsOrLoadsIsLeftOut(inside: String, named: String, gone: String) throws {
        let cleaned = try Look.clean(picture(inside))
        #expect(!cleaned.svg.lowercased().contains(gone), "\(cleaned.svg)")
        #expect(cleaned.svg.contains("<circle"))
        if !named.isEmpty { #expect(cleaned.left == [named]) }
    }

    @Test func whatStaysInsideThePictureIsKept() throws {
        let inside = "<defs><linearGradient id=\"g\"><stop offset=\"0\" stop-color=\"red\"/></linearGradient><filter id=\"f\"><feGaussianBlur stdDeviation=\"2\"/></filter></defs>"
            + "<style>svg.thinking #r { fill: url(#g); animation: spin 2s linear infinite } @keyframes spin { to { transform: rotate(360deg) } }</style>"
            + "<rect id=\"r\" width=\"9\" height=\"9\" fill=\"url(#g)\" filter=\"url( '#f' )\"><animateTransform attributeName=\"transform\" type=\"rotate\" from=\"0 5 5\" to=\"360 5 5\" dur=\"4s\" repeatCount=\"indefinite\"/></rect>"
            + "<use href=\"#r\" x=\"20\"/>"
        let cleaned = try Look.clean(picture(inside))
        #expect(cleaned.left.isEmpty, "\(cleaned.left)")
        for kept in ["linearGradient", "feGaussianBlur", "fill=\"url(#g)\"", "filter=\"url( '#f' )\"", "animateTransform", "<use href=\"#r\"", "fill: url(#g)", "@keyframes spin", "rotate(360deg)"] {
            #expect(cleaned.svg.contains(kept), "\(kept) in \(cleaned.svg)")
        }
    }

    @Test func aPictureNeedsItsBox() throws {
        #expect(try Look.clean(picture(root: "width=\"64px\" height=\"48\"")).svg.hasPrefix("<svg class=\"\" viewBox=\"0 0 64 48\">"))
        #expect(try Look.clean(picture(root: "class=\"fox\" viewBox=\"0,0 24.5 24.5\" width=\"900\" preserveAspectRatio=\"xMidYMid slice\"")).svg
            .hasPrefix("<svg class=\"fox\" viewBox=\"0 0 24.5 24.5\" preserveAspectRatio=\"xMidYMid slice\">"))
        #expect(throws: Look.Wrong.noViewBox) { try Look.clean(picture(root: "")) }
        #expect(throws: Look.Wrong.noViewBox) { try Look.clean(picture(root: "viewBox=\"0 0 0 100\"")) }
    }

    @Test func whatIsNoPictureIsNotShown() throws {
        #expect(throws: Look.Wrong.empty) { try Look.clean("<svg viewBox=\"0 0 9 9\"><g><script>1</script></g></svg>") }
        #expect(throws: Look.Wrong.tooLong) { try Look.clean(picture(String(repeating: " ", count: 200_000))) }
        #expect(throws: Look.Wrong.tooMuch) { try Look.clean(picture(String(repeating: "<g/>", count: 3_000))) }
        #expect(throws: Look.Wrong.tooMuch) { try Look.clean(picture(String(repeating: "<g>", count: 60) + String(repeating: "</g>", count: 60))) }
        for text in ["", "a fox", "<svg viewBox=\"0 0 9 9\"><circle r=\"4\"></svg>", "<html><svg viewBox=\"0 0 9 9\"><circle r=\"4\"/></html></svg>"] {
            #expect { try Look.clean(text) } throws: { error in
                if case Look.Wrong.notSVG = error { true } else { false }
            }
        }
        // What a document defines for itself is cut off with all that comes before the picture.
        let grown = "<!DOCTYPE svg [<!ENTITY a \"aaaaaaaaaa\">]>" + picture("<text>&a;</text>")
        #expect { try Look.clean(grown) } throws: { error in
            if case Look.Wrong.notSVG = error { true } else { false }
        }
    }

    @Test func anAgentsOwnWordsBecomeALook() throws {
        let read = try Look.read(["svg": .string(demo.scenario["agent.look"]), "seconds": 2], now: now)
        #expect(read.look.seconds == 2 && read.look.drawnAt == now && read.left.isEmpty)
        #expect(try Look.read(["svg": .string(picture())], now: now).look.seconds == 4)
        #expect(try Look.read(["svg": .string(picture()), "seconds": 90], now: now).look.seconds == 8)
        #expect(try Look.read(["svg": .string(picture()), "seconds": 0], now: now).look.seconds == 1)
        #expect(throws: Look.Wrong.self) { try Look.read(["seconds": 2], now: now) }
        #expect(Look.Wrong.noViewBox.description.contains("viewBox"))
    }

    @Test func aMoodIsAClassOfThePicture() throws {
        let look = try Look.read(["svg": .string(picture(root: "class=\"fox\" viewBox=\"0 0 9 9\""))], now: now).look
        let page = look.page(for: .thinking)
        #expect(page.contains("<body><svg class=\"thinking fox\" viewBox=\"0 0 9 9\">"))
        #expect(page.contains("Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\""))
        #expect(!page.contains("<script"))
    }

    @Test func moodsThatArentDrawnLookAlike() throws {
        let plain = try Look.read(["svg": .string(picture())], now: now).look
        #expect(plain.styled.isEmpty && !plain.moves)
        let told = Mood.told.map(\.mood)
        #expect(told.map(plain.shows) == Array(repeating: .resting, count: 6))

        let fox = try Look.read(["svg": .string(demo.scenario["agent.look"])], now: now).look
        #expect(fox.styled == [.thinking, .working, .asleep] && fox.moves)

        let some = try Look.read(["svg": .string(picture("<style>svg.thinking circle { fill: red } svg.asleep circle { opacity: .4 }</style>"))], now: now).look
        #expect(some.styled == [.thinking, .asleep])
        #expect(told.map(some.shows) == [.resting, .thinking, .resting, .resting, .resting, .asleep])

        // If it draws the resting one, the others aren't that, and look as without a class.
        let rest = try Look.read(["svg": .string(picture("<style>svg.resting circle { fill: red }</style>"))], now: now).look
        let bare = rest.shows(.thinking)
        #expect(!told.contains(bare) && told.map(rest.shows) == [.resting] + Array(repeating: bare, count: 5))
        #expect(rest.page(for: bare).contains("<svg class=\" "))
    }

    /// The app knows a few states by itself. Whatever others the agent draws are as good, and need nothing here.
    @Test func anAgentCanHaveStatesOfItsOwn() throws {
        let styles = "<style>.eye, .tail:hover { fill: red } svg.thinking .eye { fill: blue } svg.celebrating .eye { opacity: .5 } svg.rainy_day.big { opacity: .9 }</style>"
        let look = try Look.read(["svg": .string("<svg viewBox=\"0 0 10 10\">\(styles)<g class=\"tail\"><circle class=\"eye left\" r=\"5\"/></g></svg>")], now: now).look
        #expect(look.own.map(\.rawValue) == ["celebrating", "rainy_day", "big"] && look.styled.first == .thinking)
        #expect(look.shows(Mood(rawValue: "celebrating")).rawValue == "celebrating")
        #expect(look.page(for: Mood(rawValue: "celebrating")).contains("<svg class=\"celebrating "))
        // One that this picture doesn't know, such as from a newer device, looks as at rest.
        #expect(look.shows(Mood(rawValue: "dancing")) == .resting)
        #expect(Mood(rawValue: "rainy_day").title == "Rainy day" && Mood(written: " Rainy day ")?.rawValue == "rainy-day")
        #expect(["", "1st", "a{}", "\"><script>", String(repeating: "a", count: 41)].allSatisfy { Mood(written: $0) == nil })
        #expect(try Look.read(["svg": .string(demo.scenario["agent.look"])], now: now).look.own.isEmpty)
    }

    @Test func anAgentSaysHowItIsForAWhile() throws {
        let look = try Look.read(["svg": .string(picture("<style>svg.celebrating circle { fill: red } svg.thinking circle { fill: blue }</style>"))], now: now).look
        let read = { (arguments: JSON, look: Look?) in Feeling.read(arguments, of: look, now: self.now) }
        let glad = Mood(rawValue: "celebrating")
        #expect(read(["state": "celebrating"], look) == .success(Feeling(mood: glad, until: now.addingTimeInterval(1800))))
        #expect(read(["state": "Celebrating", "minutes": 5], look) == .success(Feeling(mood: glad, until: now.addingTimeInterval(300))))
        #expect(read(["state": "celebrating", "minutes": 1e9], look) == .success(Feeling(mood: glad, until: now.addingTimeInterval(86_400))))
        // Nothing, and the state of rest, are as usual again.
        for usual: JSON in [[:], ["state": ""], ["state": "resting"]] { #expect(read(usual, look) == .success(nil)) }

        let why = { (arguments: JSON, look: Look?) -> String in
            guard case .failure(let wrong) = read(arguments, look) else { return "" }
            return wrong.words
        }
        #expect(why(["state": "celebrating"], nil).contains("`set_look`"))
        #expect(why(["state": "thinking"], look).contains("by itself"))
        #expect(why(["state": "dancing"], look).contains("celebrating") && why(["state": "dancing"], look).contains("svg.dancing"))
        #expect(why(["state": "<b>"], look).contains("one word"))
    }

    /// What one device leaves at the server is what another has then, and nothing gets in that way that the agent couldn't draw.
    @Test func aLookAndAStateGoFromDeviceToDevice() throws {
        let look = try Look.read(["svg": .string(demo.scenario["agent.look"]), "seconds": 2.5], now: now).look
        let there = try JSON(text: look.state.written)
        #expect(Look(state: there) == look)
        for other: JSON in [.null, "fox", [:], ["svg": "<b>fox</b>"]] { #expect(Look(state: other) == nil) }
        let foreign = Look(state: ["svg": .string("<svg viewBox=\"0 0 10 10\" onload=\"alert(1)\"><script>alert(1)</script><circle r=\"5\"/></svg>"), "seconds": 900])
        #expect(foreign?.seconds == 8 && foreign?.svg.contains("circle") == true && foreign?.svg.contains("alert") == false)

        let feeling = Feeling(mood: Mood(rawValue: "celebrating"), until: now.addingTimeInterval(60))
        #expect(Feeling(state: feeling.state, now: now) == feeling)
        #expect(Feeling(state: feeling.state, now: now.addingTimeInterval(61)) == nil)
        for other: JSON in [.null, [:], ["name": "\"><script>", "until": 9e9]] { #expect(Feeling(state: other, now: now) == nil) }
    }

    @Test func aStreamTellsTheMood() {
        let event = { (name: String, type: String) in StreamEvent(name: name, data: ["item": ["type": .string(type)]]) }
        var mood = Mood.resting
        var seen: [Mood] = []
        for step in [
            event("response.created", ""), event("response.reasoning_summary_text.delta", ""), event("response.output_item.added", "mcp_call"),
            event("response.mcp_call_arguments.done", ""), event("response.output_item.done", "mcp_call"), event("response.output_item.added", "message"),
            event("response.output_text.delta", ""), event("response.output_item.done", "message"), event("response.completed", ""),
        ] {
            mood = mood.after(step)
            seen.append(mood)
        }
        #expect(seen == [.thinking, .thinking, .working, .working, .thinking, .thinking, .talking, .talking, .resting])

        // A response that ends with something to answer isn't the end of the turn.
        let ending = { (items: [JSON]) in StreamEvent(name: "response.completed", data: ["response": ["output": .array(items)]]) }
        let call: JSON = ["type": "function_call", "name": "set_look"]
        #expect(Mood.talking.after(ending([["type": "message"], call])) == .working)
        #expect(Mood.talking.after(ending([call, ["type": "function_call", "name": "ask_user"]])) == .waiting)
        #expect(Mood.working.after(ending([["type": "mcp_approval_request"]])) == .waiting)
    }

    @Test func aStatusTellsTheMoodWhereNoStreamDoes() {
        #expect(Mood.told(by: "asleep", asksUser: false, before: .talking) == .asleep)
        #expect(Mood.told(by: "waiting", asksUser: true, before: .working) == .waiting)
        #expect(Mood.told(by: "waiting", asksUser: false, before: .waiting) == .working)
        #expect(Mood.told(by: "working", asksUser: false, before: .talking) == .talking)
        #expect(Mood.told(by: "working", asksUser: false, before: .asleep) == .thinking)
        #expect(Mood.told(by: "idle", asksUser: false, before: .talking) == .resting)
    }

    @Test func whatTheAppOffersToDo() throws {
        let functions = Look.functions(has: false)
        // How it is shows only on a look of its own, so that is offered once it has one.
        #expect(functions.map(\.name) == ["set_look", "see_look"])
        #expect(Look.functions(has: true).map(\.name) == ["set_look", "see_look", "set_state"] && Set(Look.functions(has: true).map(\.name)) == Look.names)
        // It is told whether it drew itself already, so it needn't ask to know.
        #expect(functions[0].about.contains("You have none yet") && Look.functions(has: true)[0].about.contains("You have one now"))
        #expect(functions[0].about.count < 4_000)
        #expect(functions[0].tool["type"] == "function" && functions[0].tool["parameters"]["required"] == ["svg"])
        for (mood, _) in Mood.told { #expect(functions[0].about.contains("`\(mood.rawValue)`")) }
        #expect(functions[1].tool["parameters"] == ["type": "object", "properties": [:]])
    }

    @Test func whatTheAgentHearsSaysHowItCameOut() throws {
        let look = try Look.read(["svg": .string(picture("<style>svg.thinking circle { fill: red }</style>")), "seconds": 2.5], now: now).look
        let told = look.told(left: ["script"], covers: 0.03, moves: true)
        #expect(told.contains("rounds of 2.5 seconds") && told.contains("thinking") && told.contains("Only 3%") && told.contains("script"))
        #expect(look.told(left: [], covers: 0.5, moves: false) == "It's shown now, wherever you are in this app. It holds still. It has a look of its own for: thinking.")
    }

    @Test func aLookIsKeptForItsAgent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-look-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept(folder: folder)
        #expect(kept.looks.isEmpty)
        let look = try Look.read(["svg": .string(demo.scenario["agent.look"])], now: now).look
        try kept.keep(look, of: "conv_home")
        try kept.keep(look, of: "conv_other")
        #expect(Kept(folder: folder).looks == ["conv_home": look, "conv_other": look])
        try kept.keep(nil, of: "conv_home")
        #expect(Kept(folder: folder).looks == ["conv_other": look])
    }

    @Test func aCallToTheAppIsAnsweredWithWhatCameOfIt() throws {
        let given: JSON = ["svg": .string(demo.scenario["agent.look"])]
        let asked: JSON = ["questions": [["question": .string(demo.scenario["choice.question"]), "options": [["label": "North"], ["label": "South"]]]]]
        let output: [JSON] = [
            ["id": "fc_1", "type": "mcp_call", "name": "set_look", "status": "incomplete"],
            ["id": "call_1", "type": "function_call", "call_id": "call_1", "name": "set_look", "arguments": .string(given.written)],
        ]
        var needs = OpenNeeds(output: output, folder: "", home: "", since: now, does: ["set_look"])
        #expect(!needs.isEmpty && needs.needs.isEmpty && needs.next == nil && needs.hasCalls)
        #expect(needs.open == [OpenNeeds.Call(id: "call_1", name: "set_look", arguments: given)])
        #expect(needs.input == nil)
        needs.put("unknown", for: "call_9")
        #expect(needs.input == nil)
        needs.put(demo.scenario["chat.look_drawn"], for: "call_1")
        #expect(needs.open.isEmpty)
        #expect(needs.input == [["type": "function_call_output", "call_id": "call_1", "output": .string(demo.scenario["chat.look_drawn"])]])

        // Next to a question, it waits for the user's answer too.
        let question: JSON = ["id": "ask-1", "type": "function_call", "call_id": "ask-1", "name": "ask_user", "arguments": .string(asked.written)]
        var both = OpenNeeds(output: output + [question], folder: "", home: "", since: now, does: ["set_look"])
        #expect(both.isSame(as: OpenNeeds(output: output + [question], folder: "", home: "", since: now)))
        #expect(!both.isSame(as: needs) && !both.isSame(as: OpenNeeds(output: [question], folder: "", home: "", since: now)))
        both.put("done", for: "call_1")
        #expect(both.input == nil && both.next?.id == "ask-1#0")
        both.answer("ask-1#0", "North")
        #expect(both.input?.array.map { $0["call_id"].text } == ["call_1", "ask-1"])
    }

    @Test func whatWasCalledOfAnotherAppIsLeftToIt() throws {
        let asked: JSON = ["questions": [["question": .string(demo.scenario["choice.question"]), "options": [["label": "North"], ["label": "South"]]]]]
        let other: JSON = ["id": "call_2", "type": "function_call", "call_id": "call_2", "name": "ring", "arguments": "{}"]
        let own: JSON = ["id": "call_1", "type": "function_call", "call_id": "call_1", "name": "set_look", "arguments": "{}"]
        // Nothing of it is done here, not even what this app could do: the agent called another app.
        var needs = OpenNeeds(output: [own, other], folder: "", home: "", since: now, does: ["set_look"])
        #expect(needs.hasCalls && needs.open.isEmpty && needs.input == nil)
        needs.put("done", for: "call_1")
        #expect(needs.input == nil)

        // Once the user decides something here, the other app's call is told that it wasn't done.
        let question: JSON = ["id": "ask-1", "type": "function_call", "call_id": "ask-1", "name": "ask_user", "arguments": .string(asked.written)]
        var both = OpenNeeds(output: [other, question], folder: "", home: "", since: now, does: ["set_look"])
        #expect(both.open.isEmpty && both.input == nil)
        both.answer("ask-1#0", "South")
        let input = try #require(both.input)
        #expect(input[0] == ["type": "function_call_output", "call_id": "call_2", "output": .string(OpenNeeds.elsewhere)])
        #expect(input.array.map { $0["call_id"].text } == ["call_2", "ask-1"])
    }
}
