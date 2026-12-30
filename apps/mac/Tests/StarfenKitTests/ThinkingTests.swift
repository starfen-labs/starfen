import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// What the Personal Agent thinks with: its providers, the models that it may use, and who answers.
@Suite struct ThinkingTests {
    private let demo: DemoWorld

    init() throws { demo = try DemoWorld.load() }

    private func words(_ key: String) -> String { demo.scenario[key] }

    private func offer(_ key: String) -> Provider.Offer { .init(id: words(key), name: words(key), efforts: ["low", "medium", "high"]) }

    /// Two providers, where one of them has three models and the other two. The first two of them are in use.
    private func thinking() -> Thinking {
        let one = Provider(id: "one", name: "One", offers: ["models.strong", "models.named", "models.fast"].map(offer))
        let two = Provider(id: "two", name: "Two", url: "http://localhost:11434/v1", offers: ["models.local", "models.strong"].map(offer))
        var all = Thinking(providers: [one, two])
        all.allow(one.offers[0], of: one, true)
        all.allow(one.offers[1], of: one, true)
        (all.strong, all.fast) = (["one/\(words("models.strong"))"], ["one/\(words("models.named"))"])
        return all
    }

    @Test func aRefusalForWantOfAModelIsKnownByItsCode() {
        let refused = { (code: String) in WireError.refused(status: 400, code: code, message: self.words("chat.again")) }
        #expect(Thinking.isMissing(refused("model_missing")) && Thinking.isMissing(refused("model_signed_out")))
        // Any other refusal is told as it is, and so is a server that isn't there.
        #expect(!Thinking.isMissing(refused("conversation_locked")) && !Thinking.isMissing(refused("")))
        #expect(!Thinking.isMissing(WireError.cutOff))
    }

    @Test func aProviderIsReadFromItsRoute() {
        let json: JSON = [
            "data": [
                ["id": "chatgpt", "name": "ChatGPT", "kind": "chatgpt", "status": "ready", "problem": nil, "account": .string(words("owner.email")), "models": [["id": .string(words("models.strong")), "name": "Big", "about": "For hard things", "efforts": ["low"], "context": 9]]],
                ["id": "prov_1", "name": "Anthropic API", "kind": "api", "status": "failed", "problem": "The key is wrong.", "url": "https://api.anthropic.com/v1", "has_key": true, "models": []],
                ["id": "prov_2", "name": "Home", "kind": "api", "status": "ready", "problem": nil, "url": "http://127.0.0.1:11434/v1", "has_key": false, "models": [["id": .string(words("models.local"))]]],
                ["id": "chatgpt_2", "name": "ChatGPT 2", "kind": "chatgpt", "status": "signed-out", "problem": nil, "models": []],
            ],
            "problem": "You said no to ChatGPT, so nothing changed.",
        ]
        let all = Thinking(["settings": ["effort": "high", "patience": 5]], providers: json)
        #expect(all.providers.map(\.maker) == [.openAI, .anthropic, .other, .openAI])
        #expect(all.providers.map(\.isPlan) == [true, false, false, true])
        #expect(all.providers.map(\.isSignedOut) == [false, false, false, true])
        #expect(all.providers.map(\.isHere) == [false, false, true, false])
        #expect(all.providers[0].account == words("owner.email"))
        #expect(all.providers[0].offers == [.init(id: words("models.strong"), name: "Big", about: "For hard things", efforts: ["low"])])
        #expect(all.providers[1].problem == "The key is wrong." && all.providers[1].hasKey && all.providers[1].place == "api.anthropic.com/v1")
        // One that tells only an ID goes by that.
        #expect(all.providers[2].offers[0].name == words("models.local"))
        #expect(all.problem == "You said no to ChatGPT, so nothing changed.")
        #expect(all.effort == "high" && all.patience == 5 && !all.canThink)
        // Nobody is asked for a model before it is known that there is none.
        #expect(all.needsModel && !Thinking().needsModel)
    }

    @Test func theUserPicksTheFirstModelWhereNobodySaysWhichOneThatIs() {
        var all = thinking()
        all.isKnown = true
        #expect(all.unpicked == nil)
        (all.models, all.strong, all.fast) = ([], [], [])
        #expect(all.unpicked?.id == "one" && all.needsModel)
        all.providers[0].isSignedOut = true
        #expect(all.unpicked?.id == "two")
        let local = "two/\(words("models.local"))"
        all.put(local, at: 0, in: .strong)
        #expect(all.unpicked == nil && all.canThink && all.strong == [local])
        // Without a list, there is nothing to pick from.
        #expect(demo.noThinking.unpicked == nil && !demo.noThinking.canThink)
    }

    @Test func aModelThatIsPutInALineIsInUseFromThenOn() {
        var all = thinking()
        let local = "two/\(words("models.local"))"
        all.put(local, at: 1, in: .strong)
        #expect(all.strong == ["one/\(words("models.strong"))", local])
        #expect(all.model(local)?.provider == "two" && all.models.count == 3)
        // Someone who stands in the line already changes places.
        all.put(local, at: 0, in: .strong)
        #expect(all.strong == [local, "one/\(words("models.strong"))"])
        // Whoever nobody offers goes nowhere, and a line has three at most.
        all.put("two/gone", at: 0, in: .strong)
        all.put("one/\(words("models.named"))", at: 9, in: .strong)
        all.put("one/\(words("models.fast"))", at: 9, in: .strong)
        #expect(all.strong.count == Thinking.most && !all.strong.contains("two/gone") && !all.strong.contains("one/\(words("models.fast"))"))
        #expect(all.fast == ["one/\(words("models.named"))"])
    }

    @Test func someoneAlwaysAnswers() {
        var all = thinking()
        let one = all.providers[0]
        all.take(all.strong[0], outOf: .strong)
        #expect(all.strong.count == 1)
        // A model that may not be used any longer leaves its line, and somebody else stands in.
        all.allow(one.offers[0], of: one, false)
        #expect(all.models.map(\.model) == [words("models.named")])
        #expect(all.strong == all.fast && all.fast == ["one/\(words("models.named"))"])
        all.allow(one.offers[1], of: one, false)
        #expect(all.models.count == 1)
    }

    @Test func aModelIsLookedForAmongAllWhoCanBeAsked() {
        var all = thinking()
        let found = { (only: String?, called: String) in all.offers(of: only, called: called).map { one in "\(one.provider.id): " + one.offers.map(\.id).joined(separator: ", ") } }
        let (strong, named, fast, local) = (words("models.strong"), words("models.named"), words("models.fast"), words("models.local"))
        #expect(found(nil, "") == ["one: \(strong), \(named), \(fast)", "two: \(local), \(strong)"])
        #expect(found("two", "") == ["two: \(local), \(strong)"])
        // Whoever has nothing that is called like that isn't there, and neither is one that is signed out.
        #expect(found(nil, " \(local.uppercased()) ") == ["two: \(local)"] && found(nil, "nothing is called this").isEmpty)
        all = Thinking(["settings": [:]], providers: ["data": [["id": "one", "kind": "chatgpt", "status": "signed-out", "models": [["id": .string(strong)]]]]])
        #expect(found(nil, "").isEmpty)
    }

    @Test func twoOfOneNameAreToldApart() {
        var all = thinking()
        #expect(all.label("one/\(words("models.strong"))") == words("models.strong"))
        all.allow(all.providers[1].offers[1], of: all.providers[1], true)
        #expect(all.label("one/\(words("models.strong"))") == "\(words("models.strong")) · One")
        #expect(all.label("two/\(words("models.strong"))") == "\(words("models.strong")) · Two")
        #expect(all.label("gone/for/good") == "for/good")
    }

    @Test func onlyWhatIsDifferentIsSent() {
        let old = thinking()
        #expect(old.changes(since: old) == nil)
        var new = old
        (new.effort, new.patience) = ("high", 5)
        #expect(new.changes(since: old) == ["settings": ["effort": "high", "patience": 5]])
        new = old
        new.put("two/\(words("models.local"))", at: 1, in: .fast)
        let settings = new.changes(since: old)?["settings"]
        #expect(settings?["models"].array.count == 3 && settings?["strong"].isNull == true)
        #expect(settings?["models"].array.last == ["id": .string("two/\(words("models.local"))"), "name": .string(words("models.local")), "about": "", "provider": "two", "model": .string(words("models.local"))])
        #expect(settings?["fast"].array.compactMap(\.string) == new.fast)
    }

    @Test func itThinksAsMuchAsThoseWhoAnswerCan() {
        var all = thinking()
        #expect(all.efforts == ["low", "medium", "high"])
        // What is set is always there, also if nobody in the lines knows it.
        all.effort = "max"
        #expect(all.efforts == ["low", "medium", "high", "max"])
    }

    @Test func thereAreFourKindsAndEachIsCalledWhatItIs() {
        #expect(KnownPlace.all.map(\.name) == ["OpenAI subscription", "OpenAI API", "Anthropic API", "OpenAI-compatible API"])
        // The server calls an account after its maker, and numbers the next one.
        let named = { (name: String, isPlan: Bool) in Provider(id: "one", name: name, isPlan: isPlan).title }
        #expect(named("ChatGPT", true) == "OpenAI subscription" && named("ChatGPT 2", true) == "OpenAI subscription 2")
        // A name that the user gave it stays as it is, and so does an address that is called like that.
        #expect(named(words("owner.name"), true) == words("owner.name") && named("ChatGPT at work", true) == "ChatGPT at work" && named("ChatGPT", false) == "ChatGPT")
    }

    @Test func aKeySaysWhoseItIs() {
        #expect(KnownPlace.owner(ofKey: "sk-ant-" + String(repeating: "x", count: 30))?.id == "anthropic")
        #expect(KnownPlace.owner(ofKey: "sk-" + String(repeating: "x", count: 30))?.id == "openai")
        #expect(KnownPlace.owner(ofKey: "sk-ant-") == nil && KnownPlace.owner(ofKey: String(repeating: "x", count: 30)) == nil)
        // What is typed is sent without what came along when it was copied.
        var new = NewProvider(KnownPlace.all[1])
        new.key = " key \n"
        #expect(new.body == ["name": "OpenAI API", "url": "https://api.openai.com/v1", "key": "key", "insecure": false])
        #expect(NewProvider(.compatible).body["name"] == "")
    }
}

/// The browser comes back to this Mac from a page where the user signed in.
@Suite struct WayBackTests {
    @Test(.timeLimit(.minutes(1))) func theBrowserComesBackAndReadsHowItWent() async throws {
        let way = try await WayBack.open()
        defer { way.close() }
        let here = "http://127.0.0.1:\(way.port)"
        // A browser asks for an icon too. That is nothing to tell of.
        let (_, icon) = try await URLSession.shared.data(from: #require(URL(string: "\(here)/favicon.ico")))
        #expect((icon as? HTTPURLResponse)?.statusCode == 404)
        async let page = URLSession.shared.data(from: #require(URL(string: "\(here)\(WayBack.path)?state=1&code=2")))
        var visits = way.visits.makeAsyncIterator()
        let visit = try #require(await visits.next())
        #expect(visit.path == "/auth/callback?state=1&code=2")
        visit.answer("how it went")
        let (body, answer) = try await page
        #expect((answer as? HTTPURLResponse)?.statusCode == 200 && String(decoding: body, as: UTF8.self) == "how it went")
        // Loaded again, also without what came along in its address, it is the same page. Nobody is asked a second time.
        let (again, _) = try await URLSession.shared.data(from: #require(URL(string: "\(here)\(WayBack.path)")))
        #expect(String(decoding: again, as: UTF8.self) == "how it went")
        // Its button asks for the app, which nobody can who doesn't know where.
        let ask = { (path: String) async throws -> Int? in
            var request = URLRequest(url: try #require(URL(string: here + path)))
            request.httpMethod = "POST"
            return (try await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode
        }
        #expect(try await ask("/auth/open") == 404)
        #expect(try await ask(way.call) == 204)
        var calls = way.calls.makeAsyncIterator()
        #expect(await calls.next() != nil)
        way.close()
        #expect(await calls.next() == nil)
        #expect(await visits.next() == nil)
    }

    @Test func thePageTellsHowItWent() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        let template = try String(contentsOf: resources.appendingPathComponent("way-back/page.html"), encoding: .utf8)
        // Any two pictures do: the page only has to carry them.
        let (theirs, ours) = (Data("<svg id=\"theirs\"/>".utf8), Data("<svg id=\"ours\"/>".utf8))
        let page = BackPage(template: template, theirs: theirs, ours: ours, isNight: true)
        let right = page.html(problem: nil, call: "/auth/open/1"), wrong = page.html(problem: "<script>no</script> {{call}}", call: "/auth/open/1")
        #expect(right.contains("<body class=\"right\">") && right.contains("<html lang=\"en\" class=\"night\">") && right.contains("<h1>You’re signed in</h1>"))
        #expect(right.contains("fetch(\"/auth/open/1\"") && right.contains(theirs.base64EncodedString()) && right.contains(ours.base64EncodedString()) && !right.contains("{{"))
        // What went wrong can come from elsewhere: nothing in it is a part of the page, or is filled in once more.
        #expect(wrong.contains("<body class=\"wrong\">") && wrong.contains("<p>&lt;script&gt;no&lt;/script&gt; {{call}}</p>"))
        // Only what is the page's own runs there, and no two pages have the same key to that.
        let key = { (html: String) in html.range(of: "script-src 'nonce-").map { html[$0.upperBound...].prefix(36) } }
        let own = try #require(key(right))
        #expect(own.count == 36 && own != key(wrong) && right.contains("<script nonce=\"\(own)\">"))
    }

    @Test(.timeLimit(.minutes(1))) func nobodyIsWaitedForOnceItIsClosed() async throws {
        let way = try await WayBack.open()
        way.close()
        var visits = way.visits.makeAsyncIterator()
        #expect(await visits.next() == nil)
    }
}
