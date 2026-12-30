import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// How the Personal Agent remembers: the ways there are, and what each of them has in its folder.
@Suite struct RememberingTests {
    let demo: DemoWorld
    let zone = TimeZone(identifier: "Asia/Taipei") ?? .current
    /// 24 December 2026.
    let now = Date(timeIntervalSince1970: 1_798_048_000)

    init() throws { demo = try DemoWorld.load() }

    /// As a server tells it, with the folders of a home.
    private func told(_ way: String, chosen: Bool = true, from: [JSON] = [], in memory: String = "/memory") -> JSON {
        let ways = ["timeline", "topics", "direct"].map { id -> JSON in
            ["id": .string(id), "name": .string(id.capitalized), "about": "", "folder": .string("\(memory)/\(id)")]
        }
        return ["way": .string(way), "chosen": .bool(chosen), "from": .array(from), "ways": .array(ways)]
    }

    @Test func aServerTellsTheWaysThereAre() throws {
        let memory = try #require(Remembering(told("topics", from: ["timeline"])))
        #expect(memory.way == "topics" && memory.present?.name == "Topics" && memory.present?.folder == "/memory/topics")
        #expect(memory.isChosen && memory.ways.map(\.id) == ["timeline", "topics", "direct"])
        #expect(memory.sources == "Timeline")
        // They are named in their usual order, and one that nobody knows is left out.
        #expect(Remembering(told("direct", from: ["topics", "timeline", "gone"]))?.sources == "Timeline and Topics")
        #expect(Remembering(told("direct"))?.sources == nil)
        // A server from before says nothing about it.
        #expect(Remembering(nil) == nil && Remembering(["way": "timeline"]) == nil)
        #expect(Live.personal(["id": "personal", "name": "Starfen"], now: now).memory == nil)
        #expect(Live.personal(["id": "personal", "name": "Starfen", "memory": told("direct")], now: now).memory?.way == "direct")
    }

    @Test func onlySomeoneNewIsAsked() {
        var agent = PersonalAgent(name: demo.scenario["agent.name"], emoji: demo.scenario["agent.emoji"])
        #expect(!agent.asksHowToRemember)
        agent.isNew = true
        // A server from before has one way only, so there is nothing to ask.
        #expect(!agent.asksHowToRemember)
        agent.memory = Remembering(told("timeline", chosen: false))
        #expect(agent.asksHowToRemember)
        agent.isNew = false
        #expect(!agent.asksHowToRemember)
        agent.isNew = true
        agent.memory = Remembering(told("timeline"))
        #expect(!agent.asksHowToRemember)
    }

    @Test func aTopicIsAFileWithATitle() {
        let title = demo.scenario["memory.topic"], known = demo.scenario["memory.known"], likes = demo.scenario["memory.likes"]
        let topic = Topic(path: "/memory/topics/trip.md", text: "# \(title)\n\n- \(known)\n* \(likes)\n\n## Later\nA line of its own.\n")
        #expect(topic.title == title && topic.facts.map(\.text) == [known, likes, "A line of its own."])
        #expect(Set(topic.facts.map(\.id)).count == 3)
        // One without a title goes by the name of its file.
        #expect(Topic(path: "/memory/topics/trip.md", text: "- \(known)").title == "trip")
        #expect(Topic(path: "/memory/topics/trip.md", text: "").facts.isEmpty)
    }

    @Test func aLineIsChangedWhereverItIs() {
        var agent = demo.world().personal
        demo.fill(&agent, by: "topics")
        let all = agent.known.map(\.id), topics = agent.topics.count
        #expect(agent.hasMemory && agent.rest.isEmpty && topics > 1)
        agent.change(fact: agent.facts[0].id) { Fact(id: $0.id, text: demo.scenario["memory.likes"]) }
        #expect(agent.facts[0].text == demo.scenario["memory.likes"] && agent.known.map(\.id) == all)
        // A topic goes with its last line.
        for fact in agent.topics[0].facts { agent.change(fact: fact.id) { _ in nil } }
        #expect(agent.topics.count == topics - 1 && agent.topics.allSatisfy { !$0.facts.isEmpty })
        // The same in one file.
        demo.fill(&agent, by: "direct")
        let first = agent.rest[0].id
        agent.change(fact: first) { _ in nil }
        #expect(!agent.known.contains { $0.id == first } && agent.topics.isEmpty && agent.noteDays.allSatisfy { !$0 })
    }

    @Test func eachWayHasAFolderOfItsOwn() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-memory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let memory = home.appendingPathComponent("agents/personal/home/memory")
        func write(_ path: String, _ text: String, _ changed: Date) throws {
            let file = memory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: file.path)
        }
        let known = demo.scenario["memory.known"], likes = demo.scenario["memory.likes"], title = demo.scenario["memory.topic"]
        try write("timeline/MEMORY.md", "# Memory\n\n- \(known)\n- \(likes)\n", now)
        try write("timeline/2026-12-24.md", "- \(demo.scenario["memory.event"])\n", now)
        try write("timeline/2026-12-21.md", "- \(demo.scenario["memory.too"])\n", now)
        try write("topics/trip.md", "# \(title)\n\n- \(known)\n", now.addingTimeInterval(-60))
        try write("topics/tea.md", "- \(likes)\n", now)
        try write("topics/.notes.md", "- \(likes)\n", now)

        func mind(_ way: String) -> Mind { Mind(home: home, memory: Remembering(told(way, in: memory.path)), now: now, zone: zone) }
        let timeline = mind("timeline")
        #expect(timeline.rest.map(\.text) == [known, likes] && timeline.topics.isEmpty)
        #expect(timeline.noteDays == [false, false, false, true, false, false, true])
        #expect(timeline.files.map(\.name) == ["memory/timeline/", "memory/topics/"])
        #expect(timeline.files.map(\.note) == ["in use · 2 lines and 2 days of notes", "from before · 2 topics"])
        #expect(timeline.files.allSatisfy(\.isFolder) && timeline.files[0].path == memory.appendingPathComponent("timeline").path)

        // What another way wrote down isn't mixed with it. The topic that changed last comes first.
        let topics = mind("topics")
        #expect(topics.rest.isEmpty && topics.topics.map(\.title) == ["tea", title] && topics.noteDays.allSatisfy { !$0 })
        #expect(topics.files.map(\.note) == ["from before · 2 lines and 2 days of notes", "in use · 2 topics"])

        // One that begins has its folder too, with nothing in it.
        let direct = mind("direct")
        #expect(direct.rest.isEmpty && direct.topics.isEmpty)
        #expect(direct.files.map(\.note) == ["from before · 2 lines and 2 days of notes", "from before · 2 topics", "in use · nothing yet"])
    }
}
