import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// What a server answers, made of the scenario's words, and what the client makes of it.
@Suite struct LiveTests {
    let demo: DemoWorld
    let home: String
    let place: String
    let now = Date(timeIntervalSince1970: 1_798_048_000)

    init() throws {
        demo = try DemoWorld.load()
        home = "/Users/\(demo.scenario["owner.name"].lowercased())"
        place = "\(home)/trip/site"
    }

    private func event(_ name: String, _ data: JSON) -> StreamEvent { StreamEvent(name: name, data: data) }

    private func conversation(status: String, response: JSON = "resp_1") -> JSON {
        [
            "id": "conv_1", "object": "conversation", "created_at": 1_798_040_000,
            "metadata": ["agent": "claude-code", "title": .string(demo.scenario["work.title"]), "permissions": "auto-accept-edits", "session": "s1"],
            "agent": [
                "name": "claude-code", "status": .string(status), "response": response,
                "background": [["id": "t1", "description": "npm run dev", "status": "in_progress"]],
                "model": .string(demo.scenario["anthropic.strong_name"]), "effort": "high",
                "context": ["used": 76000, "limit": 200_000],
                "quota": ["plan": "max", "limits": [["window": "session", "model": nil, "used": 62.0, "resets_at": 1_798_050_000]]],
                "workspace": .string(place), "folders": [.string("\(home)/shop")],
            ],
        ]
    }

    @Test func pathsAreToldAsTheUserReadsThem() {
        #expect(Live.short(place, home: home) == "~/trip/site")
        #expect(Live.short(home, home: home) == "~")
        #expect(Live.short("/opt/tools", home: home) == "/opt/tools")
        #expect(Live.full("~/trip/site", home: home) == place)
        #expect(Live.told("\(place)/map.html", in: place, home: home) == "map.html")
        #expect(Live.told("\(home)/shop/list.md", in: place, home: home) == "~/shop/list.md")
    }

    @Test func aHelperIsToldApartFromACommand() {
        let words = demo.scenario
        let told: JSON = [
            "id": "conv_2", "object": "conversation", "created_at": 1_798_040_000, "metadata": ["agent": "claude-code"],
            "agent": [
                "name": "claude-code", "status": "working",
                "background": [
                    ["id": "t1", "description": "npm run dev", "status": "in_progress", "kind": "command"],
                    ["id": "t2", "description": .string(words["work.helper"]), "status": "in_progress", "kind": "agent"],
                    ["id": "t3", "description": "Waits", "status": "in_progress"],
                ],
            ],
        ]
        let tasks = Live.work(told, home: home).background
        #expect(tasks.map(\.kind) == [.command, .agent, nil])
        #expect(tasks.map(\.isHelper) == [false, true, false])
        // A helper goes by what its agent calls it, whole: that is no command with a part that counts.
        #expect(tasks[1].name == words["work.helper"])
    }

    @Test func whatAHelperDidIsToldAsItsAgentsOwnSteps() {
        let words = demo.scenario, page = "\(place)/\(words["files.page"])"
        let going: JSON = [
            "id": "t2", "object": "conversation.background", "description": .string(words["work.helper"]), "status": "in_progress", "kind": "agent",
            "output": .string(words["work.helper_says"]), "asked": .string(words["work.subtask"]),
            "steps": [
                ["type": "read", "about": .string(page), "paths": [.string(page)], "status": "completed"],
                ["type": "execute", "about": "ls", "status": "in_progress"],
            ],
        ]
        let told = Live.wrote(going, in: place, home: home)
        #expect(told.asked == words["work.subtask"] && told.output == words["work.helper_says"] && !told.isOver)
        #expect(told.steps.map(\.type) == ["read", "execute"])
        // A path is told from the folder of the work, as in its talk.
        #expect(told.steps.map(\.about) == [words["files.page"], "ls"])
        #expect(told.steps.map(\.isNow) == [false, true])
        #expect(told.steps[0].files == [page])
        #expect(told.doing == "Running ls")
        // One that is at no step is at what it said last. One that is over says so, for a while.
        let done: JSON = ["id": "t2", "status": "completed", "kind": "agent", "output": .string("…\n\(words["work.helper_found"])\n"), "steps": [["type": "execute", "about": "ls", "status": "completed"]]]
        let over = Live.wrote(done, in: place, home: home)
        #expect(over.isOver && over.asked == nil && over.doing == words["work.helper_found"])
        // A command tells only what it wrote, and one that tells nothing tells nothing.
        let wrote = Live.wrote(["id": "t1", "status": "in_progress", "kind": "command", "output": "one\ntwo\n"], in: place, home: home)
        #expect(wrote == SideTask.Told(output: "one\ntwo\n"))
        #expect(Live.wrote(["id": "t3", "status": "in_progress", "output": nil], in: place, home: home) == SideTask.Told())
    }

    @Test func aConversationBecomesAPieceOfWork() {
        let work = Live.work(conversation(status: "idle"), home: home)
        #expect(work.id == "conv_1")
        #expect(work.title == demo.scenario["work.title"])
        #expect(work.agent == "claude-code")
        #expect(work.folder == "~/trip/site")
        #expect(work.project == "~/trip/site")
        #expect(work.moreFolders == ["~/shop"])
        #expect(work.permissions == .edit)
        #expect(work.effort == .high)
        #expect(work.context == 0.38)
        #expect(work.plan == 0.62)
        #expect(work.background.map(\.title) == ["npm run dev"])
        #expect(work.state == .done(summary: "Done"))
        #expect(work.response == "resp_1")
        #expect(Live.work(conversation(status: "working"), home: home).state.isWorking)
        #expect(Live.work(conversation(status: "asleep", response: nil), home: home).state == .idle)
        let usage = Live.usage(conversation(status: "idle"))
        #expect(usage.plan == "max" && usage.limits == [Usage.Limit(.session, used: 62, resetsAt: Date(timeIntervalSince1970: 1_798_050_000))])
        #expect(usage.limits[0].resets(Clock(timeZone: .gmt, now: now)) == "Resets in 33 min, at 18:20")
    }

    @Test func workWithoutAFolderOfTheUsersIsToldSo() {
        var json = conversation(status: "idle").object
        var agent = json["agent"]?.object ?? [:]
        agent["workspace"] = .string("\(home)/.starfen/workspaces/conv_1")
        json["agent"] = .object(agent)
        let work = Live.work(.object(json), home: home)
        #expect(work.project.isEmpty)
        #expect(work.folder == "Temporary folder")
    }

    @Test func theMachineTellsWhichAgentsAreHere() {
        let machine: JSON = [
            "agents": [
                "opencode": ["on": false, "led": false, "permissions": "approval-required", "name": "OpenCode", "installed": true, "modes": [["id": "approval-required"], ["id": "full-access"]]],
                "codex": ["on": true, "name": "Codex", "installed": false],
                "claude-code": ["on": true, "led": true, "permissions": "auto", "model": "big", "effort": "high", "name": "Claude Code", "installed": true],
            ],
            "others": ["aider"], "folders": [.string("\(home)/trip")], "at_once": 3, "shared": .string("\(home)/Shared"), "home": .string(home),
            "time_zone": nil, "host_time_zone": "Asia/Taipei", "tailscale": ["on": true, "address": "https://mias-mac.example.ts.net"],
        ]
        let models: [JSON] = [["id": "claude-code", "resume": "claude --resume", "changes_at_once": true], ["id": "opencode", "changes_at_once": false]]
        let agents = Live.agents(machine: machine, models: models)
        #expect(agents.map(\.id) == ["claude-code", "opencode"])
        #expect(agents.map(\.changesAtOnce) == [true, false])
        #expect(agents.map(\.canBeLed) == [true, false])
        // One that the server said nothing about takes work, as the server has it.
        #expect(Live.agents(machine: ["agents": ["codex": ["name": "Codex"]]], models: []).map(\.canBeLed) == [true])
        #expect(agents[0].permissions == .auto)
        #expect(agents[0].effort == .high)
        #expect(agents[0].command == "claude --resume")
        #expect(agents[0].modes == Permissions.common)
        #expect(agents[1].isOn == false)
        #expect(agents[1].modes == [.ask, .fullAccess])
        let made = Live.machine(machine, name: demo.scenario["owner.mac"], owner: demo.scenario["owner.name"])
        #expect(made.address == "mias-mac.example.ts.net")
        #expect(made.folders == ["~/trip"])
        #expect(made.shared == "~/Shared")
        #expect(made.atOnce == 3)
        #expect(made.others == 1)
        #expect(made.timeZone.identifier == "Asia/Taipei")
        // This server says nothing of the network around it, so there is nothing to switch.
        #expect(made.tailscale == Tailscale(isOn: true, address: "mias-mac.example.ts.net") && made.network == nil)
    }

    @Test func howTheMachineIsReachedIsToldAsItIsRightNow() {
        let mac = demo.scenario["owner.mac"], near = DemoWorld.nearby, other = DemoWorld.otherNetwork
        let why = "Tailscale is off, so your devices can't reach it.", taken = "Port 7827 is taken on this network."
        func reach(_ tailscale: JSON, _ network: JSON) -> (tailscale: Tailscale, network: LocalNetwork?) { Live.reach(["tailscale": tailscale, "network": network]) }
        // Both wanted, and both there.
        let there = reach(["on": true, "address": .string("https://\(mac)"), "problem": nil, "fix": nil], ["on": true, "address": .string(near), "here": .string(near), "paused": false, "problem": nil])
        #expect(there.tailscale == Tailscale(isOn: true, address: mac))
        #expect(there.network == LocalNetwork(isOn: true, address: near, here: near))
        #expect(there.tailscale.standing == .address(mac) && there.network?.standing == .address(near))
        // Wanted, and not there: the switch stays as the owner set it, and the server's words say why.
        let away = reach(["on": true, "address": nil, "problem": .string(why), "fix": "open"], ["on": true, "address": nil, "here": .string(other), "paused": true, "problem": nil])
        #expect(away.tailscale == Tailscale(isOn: true, problem: why, fix: .open))
        #expect(away.network == LocalNetwork(isOn: true, here: other, isPaused: true))
        #expect(away.tailscale.standing == .trouble(why) && away.network?.standing == .paused)
        #expect(away.tailscale.standing.isStuck && away.network?.standing.isStuck == true)
        let missing = reach(["on": true, "address": nil, "problem": .string(why), "fix": "get"], ["on": true, "address": nil, "here": .string(near), "paused": false, "problem": .string(taken)])
        #expect(missing.tailscale.fix == .get)
        #expect(missing.network == LocalNetwork(isOn: true, here: near, problem: taken))
        #expect(missing.network?.standing == .trouble(taken))
        // On its way, off, and on no network of its own. A way to help that this app doesn't know is none.
        let coming = reach(["on": true, "address": nil, "problem": nil, "fix": "something new"], ["on": false, "address": nil, "here": nil, "paused": false])
        #expect(coming.tailscale == Tailscale(isOn: true))
        #expect(coming.network == LocalNetwork())
        #expect(coming.tailscale.standing == .settingUp && !coming.tailscale.standing.isStuck)
        // Where there is no network, there is none to switch it on for, and one that is on reaches nobody.
        #expect(coming.network?.standing == .noNetwork && LocalNetwork(isOn: true).standing == .noNetwork)
        let off = reach(["on": false, "address": nil, "problem": nil], ["on": false, "here": .string(near)])
        #expect(off.network == LocalNetwork(here: near))
        #expect(off.tailscale.standing == .off && off.network?.standing == .off)
        #expect(LocalNetwork(isOn: true, here: near).standing == .settingUp)
        // An older server tells only where it is.
        #expect(Live.reach(["tailscale": ["address": .string("https://\(mac)")]]).tailscale == Tailscale(isOn: true, address: mac))
        #expect(Live.reach(["tailscale": ["address": nil]]).tailscale == Tailscale())
        #expect(Live.reach([:]).network == nil)
    }

    @Test func aNewDeviceComesInByTheWaysThatAreThere() {
        let mac = demo.scenario["owner.mac"], near = DemoWorld.nearby
        var machine = demo.machine
        #expect(machine.ways == [.anywhere] && machine.network?.isOn == false)
        machine.network = LocalNetwork(isOn: true, address: near, here: near)
        #expect(machine.ways == [.anywhere, .nearby])
        #expect(machine.address(for: .anywhere) == "https://\(mac)" && machine.address(for: .nearby) == near)
        // An invitation is for the way that its link leads.
        var invitation = demo.invitation
        #expect(invitation.way(on: machine) == .anywhere && !invitation.isOnlyHere)
        invitation.link = near + "/#pair=K7QF3MXA9TBDW2HP"
        #expect(invitation.way(on: machine) == .nearby && !invitation.isOnlyHere)
        // It is the place that counts, however the link is written, and another port is another place.
        invitation.link = near.uppercased() + "#pair=K7QF3MXA9TBDW2HP"
        #expect(invitation.way(on: machine) == .nearby)
        invitation.link = near.replacingOccurrences(of: ":7827", with: ":7828") + "/#pair=K7QF3MXA9TBDW2HP"
        #expect(invitation.way(on: machine) == nil && !invitation.isOnlyHere)
        // With no way on, the server can only give its own address, which no other device can open.
        invitation.link = StarfenKit.localAddress + "/#pair=K7QF3MXA9TBDW2HP"
        #expect(invitation.isOnlyHere && invitation.way(on: machine) == nil)
        machine.tailscale = Tailscale(isOn: true, problem: "Tailscale is off, so your devices can't reach it.", fix: .open)
        #expect(machine.ways == [.nearby] && machine.address(for: .anywhere) == nil)
        machine.network?.isPaused = true
        machine.network?.address = nil
        #expect(machine.ways.isEmpty)
    }

    @Test func keysBecomeDevices() {
        let keys: [JSON] = [
            ["id": "key_a", "name": "Phone", "platform": "ios", "kind": "device", "scopes": ["*"], "last_used_at": .number(now.timeIntervalSince1970 - 20)],
            ["id": "key_b", "name": "Backup", "platform": "script", "kind": "script", "scopes": ["shared/photos:read"], "last_used_at": .number(now.timeIntervalSince1970 - 7200), "created_at": .number(now.timeIntervalSince1970 - 86400)],
            ["id": "key_c", "name": "Tablet", "platform": "ipados", "kind": "device", "scopes": ["*:write"], "last_used_at": nil],
        ]
        let devices = Live.devices(keys: keys, machine: Machine(name: demo.scenario["owner.mac"]), now: now)
        #expect(devices.map(\.kind) == [.mac, .phone, .script, .tablet])
        #expect(devices[0].isHere)
        #expect(devices[1].isConnected)
        #expect(devices[1].may == "Everything")
        #expect(devices[2].note == "last here 2 h ago")
        // How long each was away, in days: none for who is connected, and for who never came.
        #expect(devices.map { ($0.away * 1000).rounded() } == [0, 0, 83, 0])
        #expect(devices[2].may == "Files only")
        #expect(devices[2].files == "only shared/photos")
        #expect(devices[3].may == "Can’t manage")
        #expect(devices[0].note == "this Mac")
        // What a device runs, and since when it has its key, are told as the server has them.
        #expect(devices.map(\.system) == ["", "iOS", "", "iPadOS"])
        #expect(devices[2].since == now.addingTimeInterval(-86400) && devices[1].since == nil)
        // A Mac that came in with a key of its own is one of the devices, and says which.
        let asking: [JSON] = [["id": "key_d", "name": "Laptop", "platform": "macos", "kind": "device", "scopes": ["*:write"], "last_used_at": nil, "current": true]]
        let outside = Live.devices(keys: keys + asking, machine: Machine(name: demo.scenario["owner.mac"]), now: now)
        #expect(outside[0].note == "runs Starfen")
        #expect(outside[4].note == "this Mac")
        #expect(outside[4].isConnected)
        #expect(outside.map(\.isAsking) == [false, false, false, false, true])
        #expect(Live.scopes(for: .filesOnly) == ["shared:write", "uploads:write"])
    }

    @Test func whoALeavingDeviceLetInLeavesToo() {
        let keys: [JSON] = [("key_a", nil), ("key_b", "key_a"), ("key_c", "key_b"), ("key_d", nil)].map { id, by in
            ["id": .string(id), "name": .string(id), "platform": "ios", "kind": "device", "scopes": ["*"], "added_by": by.map(JSON.string) ?? .null]
        }
        let devices = Live.devices(keys: keys, machine: Machine(name: demo.scenario["owner.mac"]), now: now)
        #expect(devices.map(\.addedBy) == [nil, nil, "key_a", "key_b", nil])
        #expect(devices.letIn(by: "key_a").map(\.id) == ["key_b", "key_c"])
        #expect(devices.letIn(by: "key_b").map(\.id) == ["key_c"])
        #expect(devices.letIn(by: "key_d").isEmpty && devices.letIn(by: "gone").isEmpty)
        #expect([].inWords == "" && ["a"].inWords == "a" && ["a", "b"].inWords == "a and b" && ["a", "b", "c"].inWords == "a, b, and c")
    }

    @Test func aHistoryBecomesTheStream() {
        let page = demo.scenario["files.page"]
        let items: [JSON] = [
            ["id": "u1", "type": "message", "role": "user", "content": [["type": "input_text", "text": .string(demo.scenario["work.about"])]]],
            ["id": "r1", "type": "reasoning", "summary": [["type": "summary_text", "text": .string(demo.scenario["work.thought"])]]],
            ["id": "c1", "type": "mcp_call", "status": "completed", "name": "Read", "action": ["type": "read", "about": .string("\(place)/plan.txt"), "paths": [.string("\(place)/plan.txt"), .string("\(place)/notes.md")]]],
            ["id": "c2", "type": "mcp_call", "status": "completed", "name": "Write", "action": ["type": "edit", "about": .string("\(place)/\(page)"), "paths": [.string("\(place)/\(page)")], "changes": [["type": "create_file", "path": .string("\(place)/\(page)"), "diff": "+<h1>Sea days</h1>\n+<p>Two beaches.</p>"]]]],
            ["id": "c3", "type": "mcp_call", "status": "failed", "name": "Bash", "action": ["type": "execute", "about": .string(demo.command)], "error": ["type": "mcp_tool_execution_error", "content": [["type": "text", "text": "npm: not found\nmore"]]]],
            ["id": "a1", "type": "message", "role": "assistant", "content": [["type": "output_text", "text": .string(demo.scenario["work.both_done"])]]],
            ["id": "u2", "type": "message", "role": "user", "at": 1_798_047_000, "content": [["type": "input_image", "file_id": "file-1"], ["type": "input_text", "text": .string(demo.addHotels)]]],
            ["id": "c4", "type": "mcp_call", "status": "completed", "name": "TodoWrite", "action": ["type": "todo", "about": "- [x] The map\n- [ ] The hotels\n- [ ] The pier"]],
            ["id": "c5", "type": "mcp_call", "status": "in_progress", "name": "Edit", "action": ["type": "edit", "about": .string("\(place)/\(page)"), "paths": [.string("\(place)/\(page)")], "changes": [["type": "update_file", "path": .string("\(place)/\(page)"), "diff": "@@ -1,2 +1,3 @@\n <h1>Sea days</h1>\n-<p>Two beaches.</p>\n+<p>Two beaches, three hotels.</p>\n+<ul></ul>"]]]],
            ["id": "x1", "type": "starfen:model_switch"],
        ]
        let history = Live.history(items, in: place, home: home)
        #expect(history.items.map(\.id) == ["u1", "r1", "c1", "c2", "c3", "a1", "u2", "c4", "c5"])
        #expect(history.items[0].kind == .said(demo.scenario["work.about"], whileWorking: false))
        #expect(history.items[1].kind == .thought(demo.scenario["work.thought"]))
        guard case .step(let read) = history.items[2].kind, case .step(let made) = history.items[3].kind,
              case .step(let ran) = history.items[4].kind, case .step(let todo) = history.items[7].kind, case .step(let edit) = history.items[8].kind else {
            Issue.record("the calls are not steps")
            return
        }
        // A step has the paths of its files too, so that each of them can be looked at.
        #expect(read.type == "read" && read.about == "plan.txt" && read.more == "and 1 more")
        #expect(read.files == ["\(place)/plan.txt", "\(place)/notes.md"] && made.files == ["\(place)/\(page)"] && ran.files.isEmpty)
        #expect(made.type == "create" && made.about == page && made.added == 2 && made.removed == nil)
        #expect(ran.about == demo.command && ran.problem == "npm: not found")
        #expect(todo.about == "1 of 3 done")
        #expect(edit.isNow && edit.verb == "Editing" && edit.added == 2 && edit.removed == 1)
        #expect(edit.doing == "Editing \(page)")
        // What came with it is told beside the words, and not as words.
        #expect(history.items[6].kind == .said(demo.addHotels, whileWorking: false))
        #expect(history.items[6].files == [Attachment(id: "u2.0", file: "file-1", name: "Picture", isPicture: true)])
        #expect(history.items[0].files.isEmpty)
        #expect(history.checkpoints.map(\.id) == ["u1", "u2"])
        #expect(history.checkpoints[1].time == Date(timeIntervalSince1970: 1_798_047_000))
        #expect(history.checkpoints[0].time == nil)
        #expect(history.progress == Progress(done: 1, total: 3))
        // Only what changed since the user last spoke.
        #expect(history.changes.map(\.path) == [page])
        #expect(history.changes[0].isNew == false)
        #expect(history.changes[0].lines == [
            DiffLine(1, "<h1>Sea days</h1>"), DiffLine(2, "<p>Two beaches.</p>", .removed),
            DiffLine(2, "<p>Two beaches, three hotels.</p>", .added), DiffLine(3, "<ul></ul>", .added),
        ])
        #expect(Live.history(items, in: place, home: home, isGiven: true).items[0].kind == .task(demo.scenario["work.about"]))
        // From an earlier point, all that changed since then: the page that was made, and then edited.
        let whole = Live.history(items, in: place, home: home, since: "u1").changes
        #expect(whole.map(\.path) == [page] && whole[0].isNew && whole[0].added == 4 && whole[0].removed == 1)
        #expect(Live.history(items, in: place, home: home, since: "nothing").changes == history.changes)
    }

    @Test func aStreamWritesTheAnswerAsItComes() {
        var work = Live.work(conversation(status: "idle"), home: home)
        work.take(event("response.created", ["response": ["id": "resp_2", "status": "in_progress"]]), home: home, now: now)
        #expect(work.state == .working(doing: "Thinking", progress: nil))
        #expect(work.response == "resp_2")
        work.take(event("response.output_item.added", ["item": ["id": "m1", "type": "message", "status": "in_progress", "role": "assistant", "content": []]]), home: home, now: now)
        #expect(work.items.isEmpty)
        let answer = demo.scenario["chat.answer"]
        work.take(event("response.output_text.delta", ["item_id": "m1", "delta": .string(String(answer.prefix(3)))]), home: home, now: now)
        work.take(event("response.output_text.delta", ["item_id": "m1", "delta": .string(String(answer.dropFirst(3)))]), home: home, now: now)
        #expect(work.items == [WorkItem(id: "m1", .answer(answer))])
        #expect(work.state.doing == "Writing")
        let end = work.take(event("response.completed", ["response": ["id": "resp_2", "status": "completed", "output": [["id": "m1", "type": "message", "role": "assistant", "content": [["type": "output_text", "text": .string(answer)]]]]]]), home: home, now: now)
        #expect(end == .done)
        #expect(work.state == .done(summary: "Done"))
        #expect(work.changedAt == now)
    }

    @Test func aCallShowsWhatItDoesWhileItGoes() {
        var work = Live.work(conversation(status: "working"), home: home)
        work.take(event("response.output_item.added", ["item": ["id": "t1", "type": "mcp_call", "status": "in_progress", "name": "Bash", "action": ["type": "execute", "about": ""]]]), home: home, now: now)
        work.take(event("response.mcp_call_arguments.done", ["item_id": "t1", "action": ["type": "execute", "about": .string(demo.command)]]), home: home, now: now)
        #expect(work.items == [WorkItem(id: "t1", .step(Step(type: "execute", about: demo.command, isNow: true)))])
        #expect(work.state.doing == "Running \(demo.command)")
        work.take(event("response.output_item.done", ["item": ["id": "t1", "type": "mcp_call", "status": "completed", "name": "Bash", "action": ["type": "execute", "about": .string(demo.command)]]]), home: home, now: now)
        #expect(work.items == [WorkItem(id: "t1", .step(Step(type: "execute", about: demo.command)))])
    }

    @Test func aStepAtItsComputerSaysSo() {
        // A command that the Personal Agent runs there is a step at its computer, as much as a click on its screen.
        func call(_ action: JSON) -> JSON {
            ["item": ["id": "t1", "type": "mcp_call", "status": "in_progress", "name": "run", "action": action]]
        }
        let there = Live.toolNow(after: event("response.output_item.added", call(["type": "execute", "about": .string(demo.command), "computer": "computer_1"])), was: nil, home: home)
        #expect(there?.type == "execute" && there?.computer == "computer_1" && there?.isAtComputer == true)
        let here = Live.toolNow(after: event("response.output_item.added", call(["type": "execute", "about": .string(demo.command)])), was: nil, home: home)
        #expect(here?.computer == nil && here?.isAtComputer == false)
        // What it does with the screen says so by its kind, whichever computer it is.
        let screen = Live.toolNow(after: event("response.output_item.added", call(["type": "computer", "about": "Look at the screen"])), was: nil, home: home)
        #expect(screen?.isAtComputer == true)
    }

    @Test func theToolThePersonalAgentUsesIsToldWhileItGoes() {
        let plan = "\(demo.scenario["folders.project"])/\(demo.scenario["files.plan"])"
        func call(_ status: String) -> JSON {
            ["item": ["id": "t1", "type": "mcp_call", "status": .string(status), "name": "Read", "action": ["type": "read", "about": "", "paths": [.string("\(home)/\(plan)")]]]]
        }
        // Words that are written begin no tool, and end none.
        let words = event("response.output_text.delta", ["delta": .string(demo.scenario["plans.tea_ready"])])
        #expect(Live.toolNow(after: words, was: nil, home: home) == nil)
        let reading = Live.toolNow(after: event("response.output_item.added", call("in_progress")), was: nil, home: home)
        #expect(reading?.type == "read" && reading?.about == "~/\(plan)" && reading?.isNow == true && reading?.files == ["\(home)/\(plan)"])
        #expect(reading?.telling == "Reading ~/\(plan)")
        #expect(Live.toolNow(after: words, was: reading, home: home) == reading)
        // Something else that is added, such as the answer, leaves the tool as it is.
        let answer = event("response.output_item.added", ["item": ["id": "m1", "type": "message"]])
        #expect(Live.toolNow(after: answer, was: reading, home: home) == reading)
        #expect(Live.toolNow(after: event("response.output_item.done", call("completed")), was: reading, home: home) == nil)
        // A response that ends in the middle of a tool leaves none going on.
        for end in ["response.completed", "response.incomplete", "response.failed"] {
            #expect(Live.toolNow(after: event(end, ["response": ["id": "resp_1"]]), was: reading, home: home) == nil)
        }
    }

    @Test func aStepIsToldAsWhatGoesOn() {
        let page = demo.scenario["files.page"]
        #expect(Step(type: "create", about: page, isNow: true).telling == "Making \(page)")
        #expect(Step(type: "execute", about: "\(demo.command)\nand more", isNow: true).telling == "Running \(demo.command)")
        // Its computer is told with what it does there, and alone when nothing says what.
        #expect(Step(type: "computer", about: "Look at the screen", isNow: true).telling == "On its computer · look at the screen")
        #expect(Step(type: "computer", about: "", isNow: true).telling == "On its computer")
        // A tool that only a program's name tells is no news. One that says what it does is told by that.
        #expect(Step(type: "other", about: "mcp__notes__find", isNow: true).telling == "Using a tool")
        #expect(Step(type: "other", about: "", isNow: true).telling == "Using a tool")
        #expect(Step(type: "other", about: "find the tickets", isNow: true).telling == "Find the tickets")
        #expect(Step(type: "schedule", about: "", isNow: true).telling == "Setting a time")
    }

    @Test func anApprovalEndsTheResponseAndWaits() {
        var work = Live.work(conversation(status: "working"), home: home)
        let output: [JSON] = [
            ["id": "t1", "type": "mcp_call", "status": "incomplete", "name": "Bash", "action": ["type": "execute", "about": .string(demo.command)]],
            ["id": "ask-t1", "type": "mcp_approval_request", "name": "Bash", "action": ["type": "execute", "about": .string(demo.command), "reason": "Resize needs it"], "always": nil],
            ["id": "ask-t2", "type": "mcp_approval_request", "name": "Write", "action": ["type": "edit", "about": .string("\(place)/map.html"), "paths": [.string("\(place)/map.html")]], "always": "Edits in this folder"],
        ]
        let end = work.take(event("response.completed", ["response": ["id": "resp_3", "status": "completed", "output": .array(output)]]), home: home, now: now)
        guard case .waits(var needs) = end else {
            Issue.record("it doesn't wait")
            return
        }
        #expect(needs.needs.map(\.id) == ["ask-t1", "ask-t2"])
        guard case .approval(let first) = work.state.need, case .approval(let second) = needs.needs[1] else {
            Issue.record("it waits for something else")
            return
        }
        #expect(first.about == demo.command && first.reason == "Resize needs it" && first.folder == "~/trip/site" && !first.canAlways)
        #expect(second.about == "map.html" && second.type == "edit" && second.canAlways)
        #expect(work.items.last == WorkItem(id: "need.ask-t1", .need(.approval(first))))
        #expect(needs.input == nil)
        needs.allow("ask-t1")
        #expect(needs.next?.id == "ask-t2")
        #expect(needs.input == nil)
        needs.deny("ask-t2", reason: "Not this one")
        #expect(needs.next == nil)
        #expect(needs.input == [
            ["type": "mcp_approval_response", "approval_request_id": "ask-t1", "approve": true],
            ["type": "mcp_approval_response", "approval_request_id": "ask-t2", "approve": false, "reason": "Not this one"],
        ])
        work.show(needs.needs[1])
        #expect(work.items.filter { if case .need = $0.kind { true } else { false } }.count == 1)
    }

    @Test func aQuestionIsAnsweredByItsWords() throws {
        let question = demo.scenario["choice.question"]
        let asked: JSON = ["questions": [
            ["question": .string(question), "options": [["label": "North", "description": "Closer"], ["label": "South"]]],
            ["question": "When?", "multiSelect": false, "options": [["label": "Saturday"], ["label": "Sunday"]]],
        ]]
        var needs = OpenNeeds(output: [["id": "ask-1", "type": "function_call", "call_id": "ask-1", "name": "ask_user", "arguments": .string(asked.written)]], folder: "~/trip", home: home, since: now)
        guard case .question(let first) = needs.next else {
            Issue.record("no question")
            return
        }
        #expect(first == Question(id: "ask-1#0", text: question, options: [.init(title: "North", detail: "Closer"), .init(title: "South")]))
        needs.answer("ask-1#0", "North")
        #expect(needs.next?.id == "ask-1#1")
        needs.answer("ask-1#1", "Sunday")
        let input = try #require(needs.input)
        #expect(input.array.count == 1)
        #expect(input[0]["type"] == "function_call_output" && input[0]["call_id"] == "ask-1")
        #expect(try JSON(text: input[0]["output"].text) == ["answers": [.init(stringLiteral: question): "North", "When?": "Sunday"]] as JSON)
    }

    @Test func aStopASteerAndAFailureEndDifferently() {
        var work = Live.work(conversation(status: "working"), home: home)
        work.put(WorkItem(id: "t1", .step(Step(type: "execute", about: demo.command, isNow: true))))
        #expect(work.take(event("response.incomplete", ["response": ["id": "r", "status": "incomplete", "incomplete_details": ["reason": "steered"]]]), home: home, now: now) == .steered)
        #expect(work.state.isWorking)
        #expect(work.take(event("response.incomplete", ["response": ["id": "r", "status": "cancelled", "incomplete_details": nil]]), home: home, now: now) == .stopped)
        #expect(work.state == .done(summary: "Stopped"))
        #expect(work.items == [WorkItem(id: "t1", .step(Step(type: "execute", about: demo.command)))])
        let end = work.take(event("response.failed", ["response": ["id": "r2", "status": "failed", "error": ["code": "server_error", "message": "Claude Code stopped unexpectedly."]]]), home: home, now: now)
        #expect(end == .failed("Claude Code stopped unexpectedly."))
        #expect(work.items.last == WorkItem(id: "r2.error", .answer("Claude Code stopped unexpectedly.")))
        // Nobody calls that done, until it goes on.
        #expect(work.wentWrong && work.ending(at: now) == "Something went wrong: Claude Code stopped unexpectedly.")
        work.state = .working(doing: "Working", progress: nil)
        #expect(!work.wentWrong && work.problem.isEmpty)
    }

    @Test func aListTellsWhatWentWrongToo() {
        var json = conversation(status: "idle").object
        json["agent"] = ["name": "claude-code", "status": "idle", "response": "resp_1", "error": ["code": "server_error", "message": "Claude Code stopped unexpectedly."]]
        let work = Live.work(.object(json), home: home)
        #expect(work.wentWrong && work.state == .done(summary: Work.failure))
        #expect(!Live.work(conversation(status: "idle"), home: home).wentWrong)
    }

    @Test func thePersonalAgentIsReadFromItsRoute() {
        let json: JSON = [
            "id": "personal", "name": "Starfen", "called": .string(demo.scenario["agent.name"]), "emoji": .string(demo.scenario["agent.emoji"]),
            "calls": .string(demo.scenario["owner.nickname"]), "conversation": "conv_home", "ready": true,
            "next": ["at": .number(now.timeIntervalSince1970 + 3600), "since": 1, "title": "Look for train news"],
            "automations": [
                "tidy": ["title": "Tidy up its memory", "when": "Every day at 4:30", "at": "04:30", "on": true, "built_in": true, "next": .number(now.timeIntervalSince1970 + 90000), "last": nil],
                "news": ["title": "Look for train news", "when": "Once, today", "on": true, "built_in": false, "next": .number(now.timeIntervalSince1970 + 3600), "last": .number(now.timeIntervalSince1970 - 3600)],
            ],
            "scopes": [
                ["id": "memory", "name": "Memory", "description": "What you told it", "on": true, "level": "free", "tools": []],
                ["id": "agents", "name": "Agents", "description": "Gives work on", "on": true, "level": "ask", "tools": []],
                ["id": "computer", "name": "Its computer", "description": "", "on": false, "level": "free", "tools": []],
                ["id": "mcp_notes", "name": "Notes", "on": true, "level": "ask", "tools": [["id": "find", "name": "Find a note", "on": true, "changes": false, "always": false], ["id": "write", "name": "Write a note", "on": true, "changes": true, "always": true], ["id": "send", "name": "Send", "on": false]]],
            ],
            "models": [["id": "home/big", "name": .string(demo.scenario["models.strong"]), "provider": "home", "model": "big"], ["id": "home/local", "name": .string(demo.scenario["models.local"]), "provider": "home", "model": "local", "ready": false]],
            "settings": ["wake": ["min": 15, "max": 720], "contact": ["min": 60, "max": 600], "looks_around": false, "strong": ["home/big"], "fast": ["home/local", "gone"], "patience": 5],
        ]
        let zone = TimeZone(identifier: "Asia/Taipei") ?? .current
        let agent = Live.personal(json, connections: [["id": "mcp_notes", "name": "Notes", "status": "connected", "command": "notes-server"]], now: now, zone: zone)
        #expect(agent.name == demo.scenario["agent.name"])
        #expect(agent.emoji == demo.scenario["agent.emoji"] && agent.calls == demo.scenario["owner.nickname"])
        #expect(agent.next == now.addingTimeInterval(3600))
        #expect(agent.nextTitle == "look for train news")
        #expect(agent.thinking.strong == ["home/big"] && agent.thinking.fast == ["home/local", "gone"] && agent.thinking.patience == 5)
        #expect(agent.thinking.models.map(\.name) == [demo.scenario["models.strong"], demo.scenario["models.local"]])
        #expect(agent.thinking.models.map(\.isReady) == [true, false] && agent.thinking.canThink)
        #expect(agent.shortestSleep == 15 && agent.longestSleep == 720 && !agent.looksAround)
        #expect(agent.speaksEvery == 60 && agent.silentFor == 600)
        #expect(agent.plans.map(\.id) == ["news", "tidy"])
        #expect(agent.plans[1].isOwn && agent.plans[1].time == "04:30" && agent.plans[1].detail == "every day at 4:30")
        #expect(agent.wakes.map(\.isQuiet) == [true, false])
        #expect(agent.scopes.map(\.trust) == [.decide, .ask, .off])
        #expect(agent.services.map(\.name) == ["Notes"])
        #expect(agent.services[0].tools.map(\.trust) == [.look, .decide, .off])
        #expect(Live.personal(["id": "personal", "name": "Starfen", "called": nil], now: now).name == "Starfen")
        #expect(Live.patch(for: .decide) == ["on": true, "level": "free"])
    }

    @Test func aPlanIsReadWithTheTimesItComesAt() {
        let (soon, before) = (now.timeIntervalSince1970 + 3600, now.timeIntervalSince1970 - 3600)
        let json: JSON = [
            "id": "personal", "name": "Starfen",
            "automations": [
                "news": ["title": .string(demo.scenario["plans.news"]), "when": "On weekdays at 8:00", "on": true, "built_in": false, "next": .number(soon), "last": .number(before), "times": [.number(soon), .number(soon + 86400)]],
                "tea": ["title": .string(demo.scenario["plans.make_tea"]), "when": "Once, today", "on": true, "built_in": false, "next": .number(soon + 60), "last": nil],
                // One that is switched off doesn't come, and a server that wasn't asked tells no times.
                "off": ["title": .string(demo.scenario["plans.remind"]), "when": "Every day at 9:00", "on": false, "built_in": false, "next": .number(soon + 120), "last": nil, "times": []],
                "old": ["title": .string(demo.scenario["plans.tidy_title"]), "when": "Every day at 4:30", "on": true, "built_in": true, "next": .number(soon + 180), "last": nil],
            ],
        ]
        let plans = Live.personal(json, now: now).plans
        #expect(plans.map(\.id) == ["news", "tea", "off", "old"])
        #expect(plans[0].times == [Date(timeIntervalSince1970: soon), Date(timeIntervalSince1970: soon + 86400)])
        #expect(plans[0].next == Date(timeIntervalSince1970: soon) && plans[0].last == Date(timeIntervalSince1970: before))
        #expect(plans[1].times.isEmpty && plans[1].next == Date(timeIntervalSince1970: soon + 60) && plans[1].last == nil)
        #expect(plans[2].times.isEmpty && !plans[2].isOn && plans[3].times.isEmpty)
    }

    @Test func whatItDoesWithoutAskingIsKnown() {
        func agent(level: String, always: Bool) -> PersonalAgent {
            let tools: JSON = [["id": "give", "name": "Give work", "on": true, "changes": true, "always": .bool(always)], ["id": "stop", "name": "Stop work", "on": true, "changes": true, "always": false]]
            return Live.personal(["id": "personal", "name": "Starfen", "scopes": [["id": "agents", "name": "Agents", "on": true, "level": .string(level), "tools": tools]]], now: now)
        }
        // It asks before it gives work on, until the user says "always" to that, or lets it decide.
        #expect(!agent(level: "ask", always: false).handsOver)
        #expect(agent(level: "ask", always: true).handsOver)
        #expect(agent(level: "ask", always: true).scopes[0].unasked == ["give"])
        #expect(agent(level: "free", always: false).handsOver)
        #expect(!agent(level: "look", always: true).handsOver)
        #expect(!Live.personal(["id": "personal", "name": "Starfen"], now: now).handsOver)
        // It may have a computer of its own until the user switches that off.
        func withComputer(on: Bool) -> PersonalAgent {
            Live.personal(["id": "personal", "name": "Starfen", "scopes": [["id": "computer", "name": "Its own computer", "on": .bool(on), "level": "free", "tools": []]]], now: now)
        }
        #expect(withComputer(on: true).usesComputer && !withComputer(on: false).usesComputer)
        #expect(Live.personal(["id": "personal", "name": "Starfen"], now: now).usesComputer)
        #expect(Live.patch(for: .off) == ["on": false])
        // "Ask first" also takes back every "always".
        #expect(Live.patch(for: .ask) == ["on": true, "level": "ask", "always": .null])
        #expect(Live.patch(for: .look) == ["on": true, "level": "look"])
    }

    @Test func theTalkWithThePersonalAgentKeepsWhoSaidWhat() {
        let items: [JSON] = [
            ["id": "c0", "type": "compaction", "summary": [["type": "summary_text", "text": .string(demo.scenario["chat.summary"])]]],
            ["id": "u1", "type": "message", "role": "user", "at": 1_798_047_000, "content": [["type": "input_text", "text": .string(demo.scenario["chat.delegate"])]]],
            ["id": "r1", "type": "reasoning", "summary": [["type": "summary_text", "text": .string(demo.scenario["thoughts.any"])]]],
            ["id": "d1", "type": "mcp_call", "status": "in_progress", "name": "delegate", "action": ["type": "delegate", "about": .string(demo.scenario["work.about"]), "conversation": "conv_1"]],
            ["id": "a1", "type": "message", "role": "assistant", "content": [["type": "output_text", "text": .string(demo.scenario["chat.on_it"])]], "phase": "final_answer"],
        ]
        let thread = Live.thread(items, in: demo.world(at: .approval))
        #expect(thread.map(\.id) == ["c0", "u1", "d1", "a1"])
        #expect(thread[0].kind == .summary(demo.scenario["chat.summary"]))
        #expect(thread[1].kind == .user(demo.scenario["chat.delegate"]))
        #expect(thread[1].time == Date(timeIntervalSince1970: 1_798_047_000))
        guard case .handoff(let handoff) = thread[2].kind else {
            Issue.record("no handoff")
            return
        }
        #expect(handoff.work == "conv_1" && handoff.task == demo.scenario["work.about"] && handoff.status == "It’s on it.")
        #expect(thread[3].kind == .agent(demo.scenario["chat.on_it"], points: [], wokeBy: ""))
    }

    @Test func whoeverTheRequestNamesGetsTheWork() {
        let world = demo.world(at: .approval)
        let (title, task) = (demo.scenario["work.title"], demo.scenario["chat.delegate"])
        func ask(_ tool: String, _ told: JSON) -> Handoff? {
            let item: JSON = ["id": "ask-fc_1", "type": "mcp_approval_request", "name": .string(tool), "action": ["type": "delegate", "about": .string(task)], "arguments": .string(told.written)]
            guard case .approval(let approval) = OpenNeeds(output: [item], folder: "", home: home, since: now).next else { return nil }
            return Handoff(approval, in: world)
        }
        // Claude Code takes work too, and comes first. That doesn't make it the one.
        #expect(world.agent(DemoWorld.claudeCode)?.canBeLed == true)
        for agent in [DemoWorld.codex, DemoWorld.openCode, DemoWorld.claudeCode] {
            let card = ask("give", ["agent": .string(agent), "title": .string(title), "task": .string(task), "folder": .string(place)])
            #expect(card?.agent == agent && card?.title == title && card?.task == task && card?.kind == .gives)
            #expect(card?.folder == "~/trip/site" && card?.permissions == world.agent(agent)?.permissions)
            #expect(card?.work == "ask-fc_1" && card?.waits == true && card?.canAlways == false)
        }
        #expect(ask("give", ["agent": .string(DemoWorld.codex), "title": .string(title), "task": .string(task)])?.folder == "")
        // One that goes on is told by its number, and that says who is at it.
        let more = ask("say", ["work": .string(DemoWorld.tripSite), "text": .string(demo.scenario["chat.pass_on"])])
        let site = world.work(DemoWorld.tripSite)
        #expect(more?.agent == site?.agent && more?.title == site?.title && more?.folder == site?.folder)
        #expect(more?.kind == .says && more?.task == demo.scenario["chat.pass_on"])
        #expect(ask("stop", ["work": .string(DemoWorld.tripSite)])?.kind == .stops)
        // What isn't about work has no agent of its own, and says what it wants.
        let other = Handoff(Approval(id: "ask-fc_2", type: "execute", about: demo.command, reason: "On its computer."), in: world)
        #expect(other.agent == "personal" && other.title == "Wants to run \(demo.command)" && other.note == "On its computer.")
    }

    @Test func whatWasHandedOverSaysToWhom() {
        let told: JSON = ["agent": .string(DemoWorld.codex), "title": .string(demo.scenario["work.title"]), "task": .string(demo.scenario["chat.delegate"])]
        func call(_ tool: String, _ told: JSON) -> JSON {
            ["id": .string("fc_\(tool)"), "type": "mcp_call", "status": "completed", "name": .string(tool), "arguments": .string(told.written),
             "action": ["type": "delegate", "about": "Codex", "conversation": "conv_1"]]
        }
        // Looking at how far it is hands nothing over.
        let thread = Live.thread([call("give", told), call("look", ["work": "conv_1"])], in: demo.world(at: .approval))
        #expect(thread.map(\.id) == ["fc_give"])
        guard case .handoff(let handoff) = thread.first?.kind else {
            Issue.record("no handoff")
            return
        }
        #expect(handoff.agent == DemoWorld.codex && handoff.title == demo.scenario["work.title"] && handoff.task == demo.scenario["chat.delegate"])
    }

    @Test func whereItBeganAfreshIsNoSummary() {
        let said: JSON = [["type": "input_text", "text": .string(demo.scenario["chat.delegate"])]]
        let items: [JSON] = [
            ["id": "u1", "type": "message", "role": "user", "content": said],
            ["id": "c1", "type": "compaction", "summary": [["type": "summary_text", "text": "A fresh start."]], "tokens": ["before": 1200, "after": 0], "at": 1_798_047_000],
            ["id": "u2", "type": "message", "role": "user", "content": said],
            // One that kept something is a summary, as is one that doesn't say how much it kept.
            ["id": "c2", "type": "compaction", "summary": [["type": "summary_text", "text": .string(demo.scenario["chat.summary"])]], "tokens": ["before": 1200, "after": 300]],
        ]
        let thread = Live.thread(items, in: demo.world(at: .approval))
        #expect(thread.map(\.isAfresh) == [false, true, false, false])
        #expect(thread[1].time == Date(timeIntervalSince1970: 1_798_047_000))
        #expect(thread[3].kind == .summary(demo.scenario["chat.summary"]))
    }

    @Test func aFolderIsListedAsTheServerTellsIt() {
        let xml = """
        <D:multistatus xmlns:D="DAV:"><D:response><D:href>/shared/trip/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response>\
        <D:response><D:href>/shared/trip/plan%20b.txt</D:href><D:propstat><D:prop><D:resourcetype/><D:getcontentlength>1700</D:getcontentlength><D:getlastmodified>Wed, 23 Dec 2026 17:51:44 GMT</D:getlastmodified><D:getetag>"1798048304701547531"</D:getetag></D:prop></D:propstat></D:response>\
        <D:response><D:href>/shared/trip/site/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response></D:multistatus>
        """
        let entries = DavReader.entries(in: Data(xml.utf8))
        #expect(entries.map(\.path) == ["/shared/trip/", "/shared/trip/plan b.txt", "/shared/trip/site/"])
        #expect(entries.map(\.isFolder) == [true, false, true])
        #expect(entries[1].size == 1700)
        #expect(entries[1].tag == "\"1798048304701547531\"" && entries[0].tag.isEmpty)
        let changed = Date(timeIntervalSince1970: 1_798_048_304)
        #expect(entries[1].changed == changed)
        let shown = Live.entries(Array(entries.dropFirst()), clock: Clock(now: changed.addingTimeInterval(600)))
        #expect(shown.map(\.name) == ["plan b.txt", "site"] && shown.map(\.kind) == [.text, .folder])
        #expect(shown[0].note == "2 KB · 10 min ago" && shown[0].bytes == 1700 && shown[0].version == entries[1].tag)
        // The page puts them in order: folders come first.
        #expect(FileOrder().sorted(shown).map(\.name) == ["site", "plan b.txt"])
    }

    @Test func whatASearchFindsLeadsToItsConversation() {
        let hits = Live.hits([["id": "msg_1", "conversation": "conv_home", "title": "Starfen", "role": "assistant", "at": 1_798_048_772, "text": .string(demo.scenario["chat.answer"])]], clock: Clock(timeZone: TimeZone(identifier: "Asia/Taipei") ?? .current))
        #expect(hits == [Hit(id: "msg_1", kind: .said, text: demo.scenario["chat.answer"], note: "Starfen · Thu Dec 24 · 01:59", target: "conv_home")])
    }

    @Test func pathsAndQueriesAreEncoded() {
        #expect(StarfenClient.path("/v1/search", [("query", "sea & sun"), ("limit", "5"), ("after", nil)]) == "/v1/search?query=sea%20%26%20sun&limit=5")
        #expect(StarfenClient.path("/v1/models") == "/v1/models")
        #expect(StarfenClient.encoded("/shared/trip/plan b#1.txt") == "/shared/trip/plan%20b%231.txt")
        let refusal = StarfenClient.refusal(403, Data(#"{"error":{"message":"This key may not do that.","type":"invalid_request_error","param":null,"code":"insufficient_scope"}}"#.utf8))
        #expect(refusal == .refused(status: 403, code: "insufficient_scope", message: "This key may not do that."))
        // What another program says, such as a web server's page, is never shown as it came.
        let page = WireError.refusal(404, Data("<!doctype html><html><title>Not here</title></html>".utf8))
        #expect(page == .refused(status: 404, code: "", message: "What answers there isn’t Starfen (it says 404)."))
        #expect(WireError.refusal(502, Data()) == .refused(status: 502, code: "", message: "What answers there isn’t Starfen (it says 502)."))
        #expect(WireError.refusal(409, Data("Try again later.".utf8)) == .refused(status: 409, code: "", message: "Try again later."))
    }

    @Test func jsonIsReadWithoutAShapeAndWrittenInOrder() throws {
        let value = try JSON(text: #"{"b":[1,2.5,true,null,"x"],"a":{"n":-3}}"#)
        #expect(value["b"][0].int == 1)
        #expect(value["b"][1].double == 2.5)
        #expect(value["b"][2].bool == true)
        #expect(value["b"][2].int == nil)
        #expect(value["b"][3].isNull)
        #expect(value["b"][9].isNull)
        #expect(value["a"]["n"].int == -3)
        #expect(value["nothing"]["here"].text == "")
        #expect(value.written == #"{"a":{"n":-3},"b":[1,2.5,true,null,"x"]}"#)
    }

    @Test func whatWaitsForAYesIsNotToldAsDone() {
        // The server gives a call that needs a yes as one that isn't complete, and asks right after it.
        let call: JSON = ["id": "toolu_1", "type": "mcp_call", "status": "incomplete", "name": "Bash", "action": ["type": "execute", "about": "ls"]]
        let step = Live.step(call, in: "/work/trip", home: "/work")
        #expect(step.isUnfinished)
        #expect(step.words(isWanted: true) == "Wants to run")
        #expect(step.words() == "Wanted to run")
        #expect(Live.step(["type": "mcp_call", "status": "completed", "action": ["type": "execute", "about": "ls"]], in: "", home: "").words(isWanted: true) == "Ran")
        // A plan is made by being shown, whatever is said to it.
        #expect(Live.step(["type": "mcp_call", "status": "incomplete", "action": ["type": "plan", "about": "## Plan"]], in: "", home: "").words(isWanted: true) == "Planned")
    }

    @Test func everythingThatGoesBackMeansTheSamePoint() throws {
        var work = try #require(demo.world(at: .working).works.first)
        work.checkpoints = (1...10).map { Checkpoint(id: "u\($0)", time: nil, title: "before \($0)") }
        #expect(work.points.map(\.id) == ["u4", "u5", "u6", "u7", "u8", "u9", "u10"])
        #expect(work.point(picked: "u6")?.id == "u6")
        // Nothing was picked, or what was picked is from another piece of work: then it is the latest.
        #expect(work.point(picked: nil)?.id == "u10" && work.point(picked: "conv_2.u6")?.id == "u10")
        // A point that has no room on the line anymore can't be what a button there acts on.
        #expect(work.point(picked: "u2")?.id == "u10")
        work.checkpoints = []
        #expect(work.points.isEmpty && work.point(picked: "u6") == nil)
    }

    @Test func whatIsNamedTwiceStaysApart() {
        // Three files of one name were given to agents. A list is drawn by identities, so each needs one of its own.
        let picture = demo.scenario["files.picture"]
        let given = FileEntry.distinct([picture, demo.scenario["files.plan"], picture, picture].map { FileEntry(name: $0, kind: FileEntry.kind(of: $0), note: "") })
        #expect(Set(given.map(\.id)).count == 4)
        #expect(given.map(\.name) == [picture, demo.scenario["files.plan"], picture, picture] && given[0].id == picture)
        // The same holds for what a piece of work shows: an item without a name of its own, or one that came twice.
        let items = WorkItem.distinct([WorkItem(id: "", .answer("one")), WorkItem(id: "item_1", .answer("two")), WorkItem(id: "", .answer("three")), WorkItem(id: "item_1", .answer("two"))])
        #expect(Set(items.map(\.id)).count == 4 && items[1].id == "item_1")
    }

    @Test func numbersThatNoClockOrFileHasDoNoHarm() {
        // A time beyond any calendar is no time: the seconds since then would not fit a whole number.
        #expect(JSON.number(1e300).date == nil && JSON.number(-1e300).date == nil)
        #expect(JSON.number(1_798_048_304).date == Date(timeIntervalSince1970: 1_798_048_304))
        // A diff that claims to begin at the last number there is still counts on.
        let lines = Live.diff("@@ -1,2 +9223372036854775807,2 @@\n+one\n+two\n same")
        #expect(lines.count == 3 && lines[1].number == lines[0].number + 1)
        // What was used can't be less than nothing, whatever the server counted.
        let work = Live.work(["id": "conv_1", "agent": ["context": ["used": -1e300, "limit": 200_000], "quota": ["limits": [["used": -1e300]]]]], home: home)
        #expect(work.context == 0 && work.plan == 0)
    }

    @Test func workThatOnlyTalkedHasNoChangesToShow() throws {
        var work = try #require(demo.world(at: .working).works.first)
        work.changes = []
        work.items = [WorkItem(id: "a", .said("say thanks", whileWorking: false)), WorkItem(id: "b", .step(Step(type: "execute", about: "ls")))]
        #expect(!work.hasChangedFiles)
        // A change that waits for a yes, or that was refused, changed nothing.
        var waits = Step(type: "edit", about: demo.scenario["files.page"])
        waits.isUnfinished = true
        var refused = Step(type: "edit", about: demo.scenario["files.page"])
        refused.problem = Step.saidNo
        work.items += [WorkItem(id: "c", .step(waits)), WorkItem(id: "d", .step(refused))]
        #expect(!work.hasChangedFiles)
        work.items.append(WorkItem(id: "e", .step(Step(type: "create", about: demo.scenario["files.note"], added: 14))))
        #expect(work.hasChangedFiles)
    }

    @Test func whatIsReadFromFurtherBackIsPutAboveWorkThatGoesOn() {
        func said(_ id: String) -> WorkItem { WorkItem(id: id, .said(id, whileWorking: false)) }
        // The window shows the last of the history, and after it an answer that is still on its way.
        let shown = [said("item_3"), said("item_4"), said("local.u.1"), said("live_1")]
        // More was asked for, and the history was read from further back. The turn that goes on isn't in it yet.
        let read = [said("item_1"), said("item_2"), said("item_3"), said("item_4")]
        #expect(Live.joined(shown, above: read).map(\.id) == ["item_1", "item_2", "item_3", "item_4", "local.u.1", "live_1"])
        // Nothing further back was read, or nothing of it is shown: then what is shown stays as it is.
        #expect(Live.joined(shown, above: Array(read.suffix(2))) == shown)
        #expect(Live.joined(shown, above: [said("item_8"), said("item_9")]) == shown)
        #expect(Live.joined(shown, above: []) == shown && Live.joined([], above: read).isEmpty)
        // What the app put first by itself doesn't hide where the two meet, and nothing is shown twice.
        let own = [said("local.u.0")] + shown
        #expect(Live.joined(own, above: read).map(\.id) == ["item_1", "item_2", "local.u.0", "item_3", "item_4", "local.u.1", "live_1"])
    }

    @Test func aLongFolderIsToldByItsEnds() {
        #expect("~/code/trip".briefPath() == "~/code/trip")
        #expect("\(home)/code/trip".briefPath() == "\(home)/code/trip")
        #expect("\(home)/Documents/work/clients/harbor/trip".briefPath() == "/Users/…/harbor/trip")
        #expect("~/Documents/work/clients/harbor/site/trip".briefPath() == "~/…/site/trip")
        // One long name has no folders to leave out.
        #expect("/a-folder-with-a-name-that-goes-on-and-on-and-on".briefPath() == "/a-folder-with-a-name-that-goes-on-and-on-and-on")
    }

    @Test func anAnsweredQuestionSaysWhatWasAnswered() {
        let arguments = "{\"questions\":[{\"question\":\"Which beach?\",\"options\":[{\"label\":\"North\"},{\"label\":\"South\"}]},{\"question\":\"Which day?\"}]}"
        func call(_ output: String) -> JSON {
            [
                "id": "toolu_2", "type": "mcp_call", "status": "completed", "name": "AskUserQuestion",
                "action": ["type": "ask", "about": "Which beach?"], "arguments": .string(arguments), "output": .string(output),
            ]
        }
        let told = "User has answered your questions: \"Which beach?\"=\"North\", \"Which day?\"=\"Saturday\". You can now continue with the user's answers in mind."
        #expect(Live.step(call(told), in: "", home: "").answer == "North · Saturday")
        // An answer that the user typed may hold quotes of its own, in the middle or at the end of what was told.
        let typed = "User has answered your questions: \"Which beach?\"=\"The \"north\" one\", \"Which day?\"=\"The day \"after\"\". You can now continue with the user's answers in mind."
        #expect(Live.step(call(typed), in: "", home: "").answer == "The \"north\" one · The day \"after\"")
        // Without the sentence after it, the answer ends at the last quote.
        #expect(Live.step(call("\"Which day?\"=\"Sunday\""), in: "", home: "").answer == "Sunday")
        // Another agent's words for it aren't guessed at.
        #expect(Live.step(call("The user picked the first one."), in: "", home: "").answer.isEmpty)
    }

    @Test func onlyTheStepsOfThisTurnWaitForAYes() {
        var before = Step(type: "execute", about: "make")
        before.isUnfinished = true
        var now = Step(type: "edit", about: "site/map.html")
        now.isUnfinished = true
        let items = [
            WorkItem(id: "a", .task("tidy the site")), WorkItem(id: "b", .step(before)),
            WorkItem(id: "c", .said("go on", whileWorking: false)), WorkItem(id: "d", .step(Step(type: "read", about: "site/map.html"))),
            WorkItem(id: "e", .step(now)),
        ]
        let approval = Approval(id: "ask-e", type: "edit", about: "site/map.html", reason: "", folder: "/work/trip", since: Date())
        var work = Work(id: "w", title: "Tidy", agent: "claude-code", folder: "/work/trip", project: "/work/trip", state: .needsYou(.approval(approval)), items: items)
        #expect(work.wanted == ["e"])
        work.state = .done(summary: "Done")
        #expect(work.wanted.isEmpty)
    }

    @Test func aChangeThatDidNotHappenIsNotAmongTheChanges() {
        let change: JSON = ["type": "update_file", "path": "/work/trip/site/map.html", "diff": "@@ -1 +1 @@\n-old\n+new"]
        func call(_ status: String) -> JSON {
            ["type": "mcp_call", "status": .string(status), "action": ["type": "edit", "paths": ["/work/trip/site/map.html"], "changes": [change]]]
        }
        #expect(Live.changes(in: [call("completed")], folder: "/work/trip", home: "/work").map(\.path) == ["site/map.html"])
        #expect(Live.changes(in: [call("incomplete"), call("failed")], folder: "/work/trip", home: "/work").isEmpty)
    }

    @Test func whatTheUserDidNotAllowIsNotAFailure() {
        let call = { (words: String) -> JSON in
            ["id": "c1", "type": "mcp_call", "status": "failed", "action": ["type": "execute", "about": .string(self.demo.command)],
             "error": ["type": "mcp_tool_execution_error", "content": [["type": "text", "text": .string(words)]]]]
        }
        // The server tells the agent so, and Claude Code says it in its own words when it ran in a terminal.
        for words in ["The user said no.", "The user said no, and wrote this instead: later", "The user doesn't want to proceed with this tool use. The tool use was rejected."] {
            let step = Live.step(call(words), in: place, home: home)
            #expect(step.wasRefused && step.problem == Step.saidNo)
        }
        // What really failed says why, without the marks that color it in a terminal.
        let failed = Live.step(call("\u{1B}[31m✗\u{1B}[0m every link opens\n\u{1B}[1mTests:\u{1B}[0m 1 failed"), in: place, home: home)
        #expect(!failed.wasRefused && failed.problem == "✗ every link opens")
    }

    @Test func aPlanIsToldByItsFirstWords() {
        let plan: JSON = ["id": "c1", "type": "mcp_call", "status": "completed", "action": ["type": "plan", "about": "## The plan\n\n1. **First** the pier\n2. Then the links"]]
        #expect(Live.step(plan, in: place, home: home).about == "The plan")
    }

    @Test func metadataIsSentWholeWhenOnePartChanges() {
        // The server replaces metadata, so a change takes the rest along, or the title and the folder are lost.
        let kept = conversation(status: "idle")
        let changed = Live.metadata(kept, with: ["effort": "high"])
        #expect(changed["effort"] == "high")
        #expect(changed["title"] == demo.scenario["work.title"])
        #expect(changed["agent"] == "claude-code" && changed["session"] == "s1" && changed["permissions"] == "auto-accept-edits")
        // An empty value takes its part out.
        #expect(Live.metadata(kept, with: ["permissions": ""])["permissions"] == nil)
        #expect(Live.metadata(["id": "conv_2"], with: ["effort": "low"]) == ["effort": "low"])
    }
}

@Suite struct SessionTests {
    @Test func sessionsFromATerminalLeaveOutWhatWorkGoesOnWith() throws {
        let demo = try DemoWorld.load()
        let home = demo.scenario["owner.home"]
        let path = home + "/" + demo.scenario["folders.project"]
        let json = try JSON(text: """
        {"id":"claude-code","sessions":[
          {"id":"s-1","title":"\(demo.scenario["work.title"])","updated_at":1798048276},
          {"id":"s-2","title":"","updated_at":1798040000},
          {"id":"s-3","title":"\(demo.scenario["work.subtask"])"}
        ]}
        """)
        let all = Live.sessions(json, agent: "claude-code", path: path, home: home, taken: [])
        #expect(all.map(\.id) == ["s-1", "s-2"])
        #expect(all[0].title == demo.scenario["work.title"] && all[0].folder == "~/" + demo.scenario["folders.project"] && all[0].path == path)
        #expect(all[1].title == "A session without a name")
        #expect(Live.sessions(json, agent: "claude-code", path: path, home: home, taken: ["s-1"]).map(\.id) == ["s-2"])
        // What work goes on with one of them learns from the same answer when something happened there last.
        #expect(Live.touched(json) == ["s-1": Date(timeIntervalSince1970: 1_798_048_276), "s-2": Date(timeIntervalSince1970: 1_798_040_000)])
        #expect(Live.touched(.null).isEmpty)
    }

    @Test func aTimeIsToldByHowLongAgoItWas() {
        let zone = TimeZone(identifier: "Asia/Taipei") ?? .current
        // 15:00 on a Thursday.
        let now = Date(timeIntervalSince1970: 1_798_095_600)
        let clock = Clock(timeZone: zone, now: now)
        #expect(clock.ago(now.addingTimeInterval(-20)) == "just now")
        #expect(clock.ago(now.addingTimeInterval(-50 * 60)) == "50 min ago")
        #expect(clock.ago(now.addingTimeInterval(-3 * 3600 - 60)) == "3 h ago")
        #expect(clock.ago(now.addingTimeInterval(-16 * 3600)) == "yesterday")
        #expect(clock.ago(now.addingTimeInterval(-3 * 86400)) == clock.shortDay(now.addingTimeInterval(-3 * 86400)))
        // Of what is older, the year says which day it was.
        #expect(clock.ago(now.addingTimeInterval(-400 * 86400)) == "Nov 19, 2025")
        // Each time zone has its own day, also after another one was asked.
        #expect(Clock(timeZone: .gmt, now: now).ago(now.addingTimeInterval(-400 * 86400 - 9 * 3600)) == "Nov 18, 2025")
        #expect(clock.time(now) == "15:00" && Clock(timeZone: .gmt, now: now).time(now) == "07:00")
    }

    @Test func theMadeUpWorldHasSessionsToPickUp() throws {
        let world = try DemoWorld.load().world()
        #expect(world.sessions.count == 2 && world.sessions.allSatisfy { world.agent($0.agent) != nil })
    }
}

@Suite struct MindTests {
    @Test func aHomeFolderTellsWhatThePersonalAgentKeeps() throws {
        let demo = try DemoWorld.load()
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-mind-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let inner = home.appendingPathComponent("agents/personal/home")
        try FileManager.default.createDirectory(at: inner.appendingPathComponent("memory"), withIntermediateDirectories: true)
        try "# You\n\nOne line for each thing.\n\n- \(demo.scenario["owner.fact"])\n- \(demo.scenario["owner.lives"])\n".write(to: home.appendingPathComponent("USER.md"), atomically: true, encoding: .utf8)
        try "# Memory\n\n- \(demo.scenario["chat.note_this"])\n-\n".write(to: inner.appendingPathComponent("MEMORY.md"), atomically: true, encoding: .utf8)
        try "# Soul\n\n- \(demo.scenario["agent.soul"])\n".write(to: inner.appendingPathComponent("SOUL.md"), atomically: true, encoding: .utf8)
        try "# Identity\n\n- Name: \(demo.scenario["agent.name"])\n- Vibe: \(demo.scenario["agent.vibe"])\n- Emoji:\n".write(to: inner.appendingPathComponent("IDENTITY.md"), atomically: true, encoding: .utf8)
        let zone = TimeZone(identifier: "Asia/Taipei") ?? .current
        let now = Date(timeIntervalSince1970: 1_798_048_000)
        try "- A note.\n".write(to: inner.appendingPathComponent("memory/2026-12-24.md"), atomically: true, encoding: .utf8)
        try "- An older note.\n".write(to: inner.appendingPathComponent("memory/2026-12-21.md"), atomically: true, encoding: .utf8)

        let mind = Mind(home: home, now: now, zone: zone)
        #expect(mind.facts.map(\.text) == [demo.scenario["owner.fact"], demo.scenario["owner.lives"]])
        #expect(mind.rest.map(\.text) == [demo.scenario["chat.note_this"]])
        #expect(mind.soul.map(\.text) == [demo.scenario["agent.soul"]])
        #expect(mind.vibe == demo.scenario["agent.vibe"])
        #expect(mind.noteDays == [false, false, false, true, false, false, true])
        #expect(mind.files.map(\.name) == ["SOUL.md", "IDENTITY.md", "USER.md", "MEMORY.md", "memory/"])
        #expect(mind.files[2].note == "2 lines")
        var agent = PersonalAgent(name: "Starfen", emoji: "")
        mind.fill(&agent)
        #expect(agent.facts.count == 2 && agent.folder == home.appendingPathComponent("agents/personal").path)
        #expect(Mind(home: home.appendingPathComponent("nothing")).facts.isEmpty)
    }
}
