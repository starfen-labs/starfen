import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// Where work goes: the folders that it got from Starfen, and the one that the user chooses before their yes.
@Suite struct OwnFolderTests {
    let demo: DemoWorld
    let home: String
    let day = 86_400.0

    init() throws {
        demo = try DemoWorld.load()
        home = demo.scenario["owner.home"]
    }

    private var clock: Clock { Clock(timeZone: demo.timeZone, now: demo.now) }

    private func told(_ more: [String: JSON]) -> JSON {
        var one: [String: JSON] = [
            "id": "conv_1", "object": "workspace", "name": .string(demo.scenario["work.title"]), "path": .string("\(home)/.starfen/workspaces/conv_1"),
            "status": "idle", "kept": false, "usage_bytes": 148_200_000,
            "last_active_at": .number(demo.now.timeIntervalSince1970 - day), "expires_at": .number(demo.now.timeIntervalSince1970 + 29 * day), "trashed_at": nil,
        ]
        one.merge(more) { $1 }
        return .object(one)
    }

    @Test func aFolderSaysWhatBecomesOfIt() {
        let one = OwnFolder(told([:]), home: home)
        #expect(one.id == "conv_1" && one.name == demo.scenario["work.title"] && one.path == "~/.starfen/workspaces/conv_1")
        #expect(one.about(clock) == "\(OwnFolder.size(148_200_000)) · used yesterday · goes on January 22")
        // One that is used or kept doesn't go, so nothing says when.
        #expect(OwnFolder(told(["status": "in_use"]), home: home).about(clock) == "\(OwnFolder.size(148_200_000)) · in use")
        #expect(OwnFolder(told(["kept": true, "expires_at": nil]), home: home).about(clock) == "\(OwnFolder.size(148_200_000)) · used yesterday · stays")
        let away = OwnFolder(told(["status": "trashed", "expires_at": nil, "trashed_at": .number(demo.now.timeIntervalSince1970)]), home: home)
        #expect(away.status == .trashed && away.about(clock) == "In the Trash since today")
    }

    @Test func howLongTheyStayIsReadAndWritten() {
        func machine(_ kept: JSON) -> Tidying? { Live.machine(["home": .string(home), "workspaces": kept], name: "", owner: "").tidying }
        #expect(machine(["on": true, "keep_days": 7]) == Tidying(isOn: true, days: 7))
        #expect(machine(["on": false, "keep_days": 30]) == Tidying(isOn: false, days: 30))
        // A server that says nothing about it never clears them, so there is nothing to set.
        #expect(machine(nil) == nil)
        #expect(Tidying(days: 90).json == ["on": true, "keep_days": 90])
        // Turned off, the days stay as they were, for when it is turned on again.
        #expect(Tidying(isOn: false, days: 90).json == ["on": false])
    }

    @Test func workKnowsThatItsFolderIsAway() {
        func work(_ agent: JSON) -> Work { Live.work(["id": "conv_1", "agent": agent], home: home) }
        #expect(work(["status": "idle", "workspace_trashed_at": .number(demo.now.timeIntervalSince1970)]).folderAwaySince == demo.now)
        #expect(work(["status": "idle"]).folderAwaySince == nil)
    }

    // MARK: Where handed over work goes

    @Test func onlyWhatWasOpenedTakesWork() {
        var machine = demo.machine
        machine.folders = ["~/trip", "/"]
        #expect(machine.takesWork(in: "/opt/tools"))
        machine.folders = ["~/trip"]
        #expect(machine.takesWork(in: "") && machine.takesWork(in: "~/trip") && machine.takesWork(in: "~/trip/site"))
        // One beside it only begins with the same letters.
        #expect(!machine.takesWork(in: "~/trip-old") && !machine.takesWork(in: "~/shop") && !machine.takesWork(in: "~"))
    }

    @Test func theLikelyFoldersBeginWithTheOneInQuestion() {
        let world = demo.world(at: .approval)
        let all = world.likelyFolders(with: "~/photos")
        #expect(all.first == "~/photos" && Set(all).count == all.count && all.count <= 8)
        #expect(Set(all).isSuperset(of: world.machine.folders))
        #expect(world.likelyFolders() == Array(all.dropFirst()))
    }

    private func asks(_ workspace: JSON, folder: String = "") -> (needs: OpenNeeds, card: Handoff?) {
        let told: JSON = ["agent": .string(DemoWorld.codex), "title": .string(demo.scenario["work.title"]), "task": .string(demo.scenario["chat.delegate"]), "folder": .string(folder)]
        let item: JSON = [
            "id": "ask_1", "type": "mcp_approval_request", "name": "give", "arguments": .string(told.written),
            "action": ["type": "delegate", "about": .string(demo.scenario["chat.delegate"]), "workspace": workspace],
        ]
        let needs = OpenNeeds(output: [item], folder: "", home: home, since: demo.now)
        guard case .approval(let approval) = needs.next else { return (needs, nil) }
        return (needs, Handoff(approval, in: demo.world(at: .approval)))
    }

    @Test func aCardSaysWhereTheWorkReallyGoes() {
        // The agent may name a folder in its own way. What counts is what the server made of that.
        #expect(asks(.string("\(home)/trip/site"), folder: "site").card?.folder == "~/trip/site")
        let new = asks(nil).card
        #expect(new?.folder == "" && new?.asksWhere == true)
        // Once it is decided, nothing can be chosen anymore.
        var over = new
        over?.waits = false
        #expect(over?.asksWhere == false)
    }

    @Test func theYesTakesTheChosenFolderAlong() throws {
        func answer(_ change: JSON?, always: Bool = false) -> JSON? {
            var needs = asks(nil).needs
            needs.allow("ask_1", always: always, changing: change)
            return needs.input?.array.first
        }
        let plain: JSON = ["type": "mcp_approval_response", "approval_request_id": "ask_1", "approve": true]
        #expect(answer(nil) == plain)
        let chosen = answer(["folder": .string("\(home)/shop")])
        #expect(chosen?["approve"].bool == true && chosen?["always"].bool == nil)
        let change = try JSON(text: chosen?["arguments"].text ?? "")
        #expect(change == ["folder": .string("\(home)/shop")])
        // A new folder is no folder at all to the server.
        #expect(answer(["folder": nil], always: true)?["arguments"].text == #"{"folder":null}"#)
        #expect(answer(nil, always: true)?["always"].bool == true)
    }
}
