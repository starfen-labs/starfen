import Foundation
import Testing
import StarfenDemo
@testable import StarfenKit

/// A server that keeps what it was asked, and tells of one skill whatever that was.
private final class Teacher: Transport, @unchecked Sendable {
    let skill: JSON
    private let lock = NSLock()
    private var heard: [WireRequest] = []

    init(_ skill: JSON) { self.skill = skill }

    var requests: [WireRequest] { lock.withLock { heard } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock { heard.append(request) }
        let isList = request.method == "GET" && !request.path.contains("/v1/skills/")
        let isAway = request.path.contains("put_away=true")
        return WireResponse(status: 200, body: Data((isList ? ["data": isAway ? [] : [skill], "has_more": false] : skill).written.utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

@Suite struct SkillsTests {
    let demo: DemoWorld
    let clock: Clock

    init() throws {
        demo = try DemoWorld.load()
        clock = Clock(timeZone: demo.timeZone, now: demo.now)
    }

    /// The skill of the scenario, as a server tells of it.
    private func told(_ more: [String: JSON] = [:]) -> JSON {
        var skill: [String: JSON] = [
            "id": .string(demo.scenario["skill.name"]), "object": "skill", "name": .string(demo.scenario["skill.name"]),
            "description": .string(demo.scenario["skill.use"]), "written_by": "user", "uses": 0, "used_at": nil, "put_away_at": nil, "automations": [],
        ]
        skill.merge(more) { $1 }
        return .object(skill)
    }

    /// A call of the agent's own tools for its skills, as it waits for a yes.
    private func call(_ tool: String, _ arguments: JSON, action: JSON, server: String = "personal") -> JSON {
        [
            "type": "mcp_approval_request", "id": "mcpr_1", "server_label": .string(server), "name": .string(tool),
            "arguments": .string(arguments.written), "action": action,
        ]
    }

    private func edit(_ kind: String, diff: String) -> JSON {
        let file = "/home/skills/\(demo.scenario["skill.name"])/SKILL.md"
        return ["type": "edit", "paths": [.string(file)], "changes": [["type": .string(kind), "path": .string(file), "diff": .string(diff)]]]
    }

    // MARK: What is known of one

    @Test func aSkillTellsWhoWroteItAndWhenItWasUsed() {
        let name = demo.scenario["agent.name"], hour = 3600.0
        let new = Skill(told())
        #expect(new.id == demo.scenario["skill.name"] && new.about == demo.scenario["skill.use"] && !new.isOwn)
        #expect(new.lately(clock) == "" && new.facts(clock, plans: [], agent: name) == "No use noted yet.")

        let used = demo.now.timeIntervalSince1970 - 2 * hour
        var own = Skill(told(["written_by": "agent", "uses": 1, "used_at": .number(used)]))
        #expect(own.lately(clock) == "Used 2 h ago")
        #expect(own.facts(clock, plans: [], agent: name) == "\(name) wrote this. Used once, 2 h ago.")
        own.uses = 11
        #expect(own.facts(clock, plans: [], agent: name) == "\(name) wrote this. Used 11 times, the last time 2 h ago.")

        // One that was put away tells of that first.
        let away = Skill(told(["id": "away~1", "uses": 2, "used_at": .number(used), "put_away_at": .number(demo.now.timeIntervalSince1970 - hour)]))
        #expect(away.id == "away~1" && away.name == demo.scenario["skill.name"] && away.lately(clock) == "Put away 1 h ago")
    }

    @Test func aSkillKnowsWhichPlansNeedIt() {
        let tea = Plan(id: "tea", time: "", title: demo.scenario["plans.make_tea"], detail: "")
        let news = Plan(id: "news", time: "", title: demo.scenario["skill.report"], detail: "")
        var skill = Skill(told(["automations": ["tea", "gone"]]))
        #expect(skill.needs(among: [tea, news]) == [tea.title])
        #expect(skill.facts(clock, plans: [tea, news], agent: "") == "No use noted yet. “\(tea.title)” needs it.")
        skill.plans = ["news", "tea"]
        #expect(skill.facts(clock, plans: [tea, news], agent: "") == "No use noted yet. “\(tea.title)” and “\(news.title)” need it.")
    }

    // MARK: What the agent wants to do with one

    @Test func whatItWantsToDoWithASkillIsAskedInWords() throws {
        let name = demo.scenario["skill.name"], use = demo.scenario["skill.use"], text = demo.scenario["skill.first"]
        let whole: JSON = ["name": .string(name), "description": .string(use), "text": .string(text)]
        let writes = try #require(SkillWish(call("write", whole, action: edit("create_file", diff: "+\(text)"))))
        #expect(writes.deed == .writes && writes.about == use && writes.text == text && writes.words == "write the skill “\(name)”")

        let part: JSON = ["name": .string(name), "old": .string(text), "text": .string(use)]
        let changes = try #require(SkillWish(call("write", part, action: edit("update_file", diff: "-\(text)\n+\(use)"))))
        #expect(changes.deed == .changes && changes.text.isEmpty && changes.words == "change the skill “\(name)”")

        let gone = try #require(SkillWish(call("remove", ["name": .string(name)], action: ["type": "skill", "about": .string(name)])))
        #expect(gone.deed == .putsAway && gone.words == "put the skill “\(name)” away")

        // A service may have tools of the same names, and the agent others that change files.
        #expect(SkillWish(call("write", whole, action: edit("create_file", diff: ""), server: "notes")) == nil)
        #expect(SkillWish(call("remove", ["name": .string(name)], action: ["type": "automation"])) == nil)
        #expect(SkillWish(call("write", ["id": "tea"], action: ["type": "automation"])) == nil)
    }

    @Test func theCardShowsAllThatWouldComeAndGo() throws {
        let name = demo.scenario["skill.name"], text = demo.scenario["skill.first"], plan = demo.scenario["plans.make_tea"]
        func card(_ item: JSON) throws -> Handoff {
            let needs = OpenNeeds(output: [item], folder: "", home: "", since: demo.now)
            guard case .approval(let approval) = try #require(needs.next) else { throw CancellationError() }
            return Handoff(approval, in: demo.world())
        }
        let whole: JSON = ["name": .string(name), "description": .string(demo.scenario["skill.use"]), "text": .string(text)]
        let new = try card(call("write", whole, action: edit("create_file", diff: "+\(text)")))
        #expect(new.waits && new.skill?.deed == .writes && new.task == text && new.title == "Wants to write the skill “\(name)”")

        let change = edit("update_file", diff: "@@ -5 +5 @@\n-\(demo.scenario["skill.brief"])\n+\(demo.scenario["skill.briefer"])")
        let changed = try card(call("write", ["name": .string(name)], action: change))
        #expect(changed.skill?.deed == .changes && changed.task.isEmpty)
        #expect(changed.lines.filter { $0.kind == .removed }.map(\.text) == [demo.scenario["skill.brief"]])
        #expect(changed.lines.filter { $0.kind == .added }.map(\.text) == [demo.scenario["skill.briefer"]])

        let needed = "Used in the plan “\(plan)”."
        let gone = try card(call("remove", ["name": .string(name)], action: ["type": "skill", "about": .string(name), "reason": .string(needed)]))
        #expect(gone.skill?.deed == .putsAway && gone.note == needed)
    }

    @Test(arguments: [
        ("skill_new", "Wrote the skill", "Wanted to write the skill"), ("skill_change", "Changed the skill", "Wanted to change the skill"),
        ("skill_away", "Put away the skill", "Wanted to put away the skill"),
    ])
    func theTalkTellsWhatItDidWithOne(type: String, done: String, refused: String) {
        var step = Step(type: type, about: demo.scenario["skill.name"])
        #expect(step.words() == done)
        step.problem = Step.saidNo
        #expect(step.words() == refused)
    }

    // MARK: On the way to the server

    @Test func aFolderGoesWithAllThatIsInIt() throws {
        let files = FileManager.default, name = demo.scenario["skill.name"], more = demo.scenario["skill.more"]
        let place = files.temporaryDirectory.appendingPathComponent("starfen-skill-\(UUID().uuidString)")
        defer { try? files.removeItem(at: place) }
        let home = place.appendingPathComponent(name)
        try files.createDirectory(at: home.appendingPathComponent("lists"), withIntermediateDirectories: true)
        try demo.scenario["skill.first"].write(to: home.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try demo.scenario["skill.brief"].write(to: home.appendingPathComponent("lists/\(more)"), atomically: true, encoding: .utf8)
        // What the Mac keeps there, and what lies elsewhere, stays here.
        try Data().write(to: home.appendingPathComponent(".DS_Store"))
        let secret = place.appendingPathComponent(demo.scenario["files.plan"])
        try demo.scenario["skill.long"].write(to: secret, atomically: true, encoding: .utf8)
        try files.createSymbolicLink(at: home.appendingPathComponent(demo.scenario["files.plan"]), withDestinationURL: secret)

        let folder = try SkillFolder(home)
        #expect(folder.files.map(\.path).sorted() == ["\(name)/SKILL.md", "\(name)/lists/\(more)"])
        #expect(folder.files.first { $0.path.hasSuffix(more) }?.data == Data(demo.scenario["skill.brief"].utf8))
        // Anything else goes as it is, and the server unpacks it.
        #expect(try SkillFolder(secret).files.map(\.path) == [demo.scenario["files.plan"]])
        #expect(throws: SkillFolder.Problem.self) { try SkillFolder(place.appendingPathComponent("nothing")) }

        for index in 0..<SkillFolder.most { try Data().write(to: home.appendingPathComponent("lists/\(index)")) }
        #expect(throws: SkillFolder.Problem.self) { try SkillFolder(home) }
    }

    @Test func aClientTeachesReadsAndPutsAway() async throws {
        let name = demo.scenario["skill.name"], more = demo.scenario["skill.more"], text = demo.scenario["skill.first"]
        let teacher = Teacher(told(["text": .string(text), "files": [.string(more)], "path": .string("/home/skills/\(name)")]))
        let client = StarfenClient(transport: teacher)
        var folder = try SkillFolder(URL(fileURLWithPath: #filePath))
        folder.files = [("\(name)/SKILL.md", Data(text.utf8)), ("\(name)/\(more)", Data())]
        #expect(try await client.addSkill(folder).id == name)
        #expect(try await client.skill(name) == Skill.Page(text: text, files: [more], path: "/home/skills/\(name)"))
        let all = try await client.skills()
        #expect(all.known.map(\.id) == [name] && all.away.isEmpty)
        #expect(try await client.putSkill(name, away: true).id == name)
        // What was put away has a name that isn't one: it goes as part of a path all the same.
        try await client.deleteSkill("\(name)~1 2")

        let asked = teacher.requests
        let form = String(decoding: asked[0].body ?? Data(), as: UTF8.self)
        #expect(asked[0].method == "POST" && asked[0].path == "/v1/skills")
        #expect(form.contains("name=\"files[]\"; filename=\"\(name)/SKILL.md\"") && form.contains("filename=\"\(name)/\(more)\"") && form.contains(text))
        #expect(asked.suffix(2).map(\.method) == ["POST", "DELETE"] && asked.last?.path == "/v1/skills/\(name)~1%202")
        #expect(String(decoding: asked[asked.count - 2].body ?? Data(), as: UTF8.self) == "{\"put_away\":true}")
    }

    @Test func aSkillGoesFromOneListToTheOtherUnderItsNewName() throws {
        var personal = demo.world().personal
        let known = try #require(personal.skills), away = personal.skillsAway
        var skill = try #require(known.last)
        let name = skill.id
        (skill.id, skill.putAwayAt) = ("\(name)~1", clock.now)
        personal.move(skill, was: name)
        // The newest of those that were put away comes first.
        #expect(personal.skills == known.dropLast() && personal.skillsAway == [skill] + away)
        (skill.id, skill.putAwayAt) = (name, nil)
        personal.move(skill, was: "\(name)~1")
        #expect(personal.skillsAway == away && personal.skills?.count == known.count && personal.skills?.contains { $0.id == name } == true)
        #expect(personal.skills == personal.skills?.sorted(by: Skill.byName))
    }
}
