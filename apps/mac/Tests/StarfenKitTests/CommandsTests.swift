import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// What a message can begin with: the app's own commands and an agent's, and which of them comes first.
@Suite struct CommandsTests {
    let demo: DemoWorld
    /// The two that the scenario's agent brings: one that needs more words, and one with another name too.
    let first: String
    let second: String

    init() throws {
        demo = try DemoWorld.load()
        first = demo.scenario["commands.first"]
        second = demo.scenario["commands.second"]
    }

    private func names(_ typed: String, isPersonal: Bool = false) -> [String] {
        Commands.list(ours: Commands.ours(isPersonal: isPersonal), agents: demo.commands, typed: typed).map(\.name)
    }

    private func parsed(_ text: String) -> [String]? {
        Commands.parse(text).map { [$0.name, $0.more] }
    }

    @Test func aSlashOpensTheListUntilASpaceComes() {
        #expect(Commands.opens("/"))
        #expect(Commands.opens("/mo"))
        #expect(!Commands.opens("/model "))
        #expect(!Commands.opens("/\(first)\n"))
        #expect(!Commands.opens(""))
        #expect(!Commands.opens("a/b"))
    }

    @Test func eachKindOfTalkHasItsOwn() {
        let work = Commands.ours(isPersonal: false).map(\.name)
        let personal = Commands.ours(isPersonal: true).map(\.name)
        #expect(work.contains("model") && work.contains("rewind") && work.contains("rename") && !work.contains("memory"))
        // The Personal Agent gets its name in its mind, or by being told. A talk with it has none of its own.
        #expect(personal.contains("memory") && !personal.contains("model") && !personal.contains("add-dir") && !personal.contains("rename"))
        // Both can be asked on the side and copied from, look as the user likes, and tell what there is.
        for name in ["btw", "copy", "theme", "help"] { #expect(work.contains(name) && personal.contains(name)) }
        #expect(Commands.ours("btw", in: Commands.ours(isPersonal: true))?.needsMore == true)
        #expect(Commands.ours(isPersonal: false).allSatisfy { $0.isOurs })
        // Both begin afresh, by any of its names. What stays of the time before differs, and so do the words.
        let clears = [false, true].compactMap { Commands.ours("new", in: Commands.ours(isPersonal: $0)) }
        #expect(clears.map(\.name) == ["clear", "clear"] && Commands.ours("reset", in: Commands.ours(isPersonal: true))?.name == "clear")
        #expect(clears[0].about.contains("/resume") && !clears[1].about.contains("/resume"))
        #expect(Set(work).count == work.count)
    }

    @Test func whatMostPeopleReachForComesFirst() throws {
        let all = names("/")
        #expect(Array(all.prefix(5)) == ["clear", "resume", "rewind", "btw", "model"])
        // What the agent brings is all there, after those.
        let status = try #require(all.firstIndex(of: "status"))
        let own = try #require(all.firstIndex(of: first))
        #expect(status < own && all.contains(second))
        #expect(Set(all).count == all.count)
        // The Personal Agent has fewer of the app's own.
        #expect(!names("/", isPersonal: true).contains("rewind"))
    }

    @Test func whatWasTypedChoosesByNameThenByAnotherNameThenByAPart() {
        #expect(names("/" + second.prefix(2)) == [second])
        // Another name of a command finds it too.
        #expect(names("/" + demo.scenario["commands.second_alias"]) == [second])
        // Beginning afresh is found by its other name, after those whose own name begins so.
        #expect(names("/re") == ["resume", "rewind", "rename", "clear"])
        #expect(names("/cl") == ["clear"] && names("/new") == ["clear"] && names("/cl", isPersonal: true) == ["clear"])
        // A name that begins so comes first, and then those with another name that does, the most useful first.
        #expect(names("/co") == ["copy", "resume", "usage"])
        #expect(names("/dir") == ["add-dir"])
        #expect(names("/MOD") == ["model"])
        #expect(names("/zz").isEmpty)
    }

    @Test func theAppsOwnStandsForAnAgentsOfTheSameName() {
        let same = [Command("model", about: demo.scenario["commands.first_about"]), Command("usage"), Command(first)]
        let all = Commands.list(ours: Commands.ours(isPersonal: false), agents: same, typed: "/")
        #expect(all.filter { $0.name == "model" }.map(\.isOurs) == [true])
        // "usage" is one of the app's own too, which shows the plan itself.
        #expect(all.filter { $0.name == "usage" }.map(\.isOurs) == [true])
        // "cost" is another name of that one, so an agent's command of that name is left out.
        let other = Commands.list(ours: Commands.ours(isPersonal: false), agents: [Command("cost")], typed: "/")
        #expect(!other.contains { $0.name == "cost" })
        #expect(all.contains { $0.name == first && !$0.isOurs })
    }

    @Test func aMessageIsReadForItsCommand() {
        let more = demo.scenario["chat.later"]
        #expect(parsed("/\(first)") == [first, ""])
        #expect(parsed("/\(first)   \(more)  ") == [first, more])
        #expect(parsed("/\(first)\n\(more)") == [first, more])
        // A slash anywhere else is a slash, and one alone names nothing.
        #expect(parsed("\(more) /\(first)") == nil)
        #expect(parsed("/") == nil)
        #expect(parsed("/ \(first)") == nil)
        #expect(parsed("") == nil)
    }

    @Test func aCommandSaysWhetherItNeedsMoreWords() {
        #expect(demo.commands.map(\.needsMore) == [true, false, false])
        #expect(!Command("model", hint: "[name]").needsMore)
        #expect(!Command(first, hint: "<optional day>").needsMore)
        #expect(!Command(first).needsMore)
    }

    @Test func oneOfTheAppsOwnIsFoundByAnyOfItsNames() {
        let ours = Commands.ours(isPersonal: false)
        #expect(Commands.ours("rewind", in: ours)?.name == "rewind")
        #expect(Commands.ours("undo", in: ours)?.name == "rewind")
        #expect(Commands.ours("cost", in: ours)?.name == "usage" && Commands.ours("status", in: ours)?.name == "status")
        #expect(Commands.ours(first, in: ours) == nil)
        // The Personal Agent has no folder to go back in.
        #expect(Commands.ours("rewind", in: Commands.ours(isPersonal: true)) == nil)
    }

    @Test func anAgentsCommandsAreReadAsTheServerTellsThem() {
        let scenario = demo.scenario
        let told: JSON = [
            ["name": .string(first), "hint": .string(scenario["commands.first_hint"]), "description": .string(scenario["commands.first_about"])],
            ["name": .string(second), "aliases": [.string(scenario["commands.second_alias"])], "description": .string(scenario["commands.second_about"])],
            ["name": .string(scenario["commands.third"]), "description": .string(scenario["commands.third_about"])],
            ["hint": "one without a name"],
            ["name": ""],
        ]
        #expect(Commands.agents(told) == demo.commands)
        #expect(Commands.agents(told).allSatisfy { !$0.isOurs })
        #expect(Commands.agents(nil).isEmpty)
    }

    @Test func aConversationBringsItsAgentsCommands() {
        let conversation: JSON = [
            "id": "conv_1", "metadata": ["agent": "claude-code"],
            "agent": ["name": "claude-code", "status": "idle", "commands": [["name": .string(first), "hint": .string(demo.scenario["commands.first_hint"])]]],
        ]
        let work = Live.work(conversation, home: "/Users/\(demo.scenario["owner.name"].lowercased())")
        #expect(work.commands == [Command(first, hint: demo.scenario["commands.first_hint"])])
    }

    @Test func theMadeUpWorldHasCommandsOfItsAgents() throws {
        let world = demo.world(at: .done)
        #expect(world.work(DemoWorld.tripSite)?.commands == demo.commands)
        #expect(world.work(DemoWorld.resize)?.commands.isEmpty == true)
        #expect(world.personal.commands.map(\.name) == ["clear", "compact"])
    }
}
