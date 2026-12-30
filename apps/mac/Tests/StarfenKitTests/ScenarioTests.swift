import Foundation
import Testing
@testable import StarfenDemo
import StarfenKit

@Suite struct ScenarioTests {
    @Test func aFileIsRead() throws {
        let text = "# A comment.\nname = \"Mia\" # Another.\n\n[files]\nplan = \"a \\\"b\\\"\"\nall = [\n  \"one\", # The first.\n  \"two\",\n]\nnone = []\n"
        let read = try Scenario.read(text)
        #expect(read.map(\.0) == ["name", "files.plan", "files.all", "files.none"])
        #expect(read.map(\.1) == [.one("Mia"), .one("a \"b\""), .many(["one", "two"]), .many([])])
    }

    @Test(arguments: [
        ("a = 'b'\n", 1),
        ("\na = \"b\nc = \"d\"\n", 2),
        ("a = [\"b\" \"c\"]\n", 1),
        ("a = [\"b\",\n", 1),
        ("a = 1\n", 1),
        ("a b = \"c\"\n", 1),
        ("[a b]\n", 1),
        ("a = \"b\" c\n", 1),
        ("a = \"\\u00e9\"\n", 1),
    ])
    func aFileThatSaysMoreIsNotRead(text: String, line: Int) {
        #expect { try Scenario.read(text) } throws: { ($0 as? Scenario.Wrong)?.line == line }
    }

    @Test func aTemplateIsFilled() throws {
        let scenario = try Scenario(folder: #require(Scenario.folder()))
        #expect(scenario.fill("{owner.name} and {agent.name}") == "\(scenario["owner.name"]) and \(scenario["agent.name"])")
        #expect(scenario.fill("nothing to fill") == "nothing to fill")
    }

    @Test func theWorldIsBuiltAtEveryMoment() throws {
        let demo = try DemoWorld.load()
        for moment in DemoMoment.allCases {
            let world = demo.world(at: moment)
            #expect(world.machine.name == "\(demo.scenario["owner.name"])’s Mac")
            #expect(world.works.count == 4)
            #expect(world.agents.map(\.monogram) == ["CC", "Cx", "OC"])
        }
        #expect(demo.world(at: .working).busy == 2)
        #expect(demo.world(at: .approval).waiting.map(\.id) == [DemoWorld.resize])
        #expect(demo.world(at: .done).work(DemoWorld.tripSite)?.state.isDone == true)
    }
}
