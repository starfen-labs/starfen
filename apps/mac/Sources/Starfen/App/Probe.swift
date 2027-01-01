#if DEMO
import AppKit
import StarfenDemo
import StarfenKit

/// Drives a server through the same source the window uses, and prints what the world looks like after.
enum Probe {
    /// With `shown`, the steps are taken in the app's own window, and the world isn't printed at the end.
    static func run(_ steps: [String], model: AppModel, shown: Bool = false) async {
        let habits = Habits()
        keepOffTheClipboard(model)
        // Its window is out of sight, and the system would let such an app doze: then nothing it measures is true.
        let isAwake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "It is measured")
        defer { ProcessInfo.processInfo.endActivity(isAwake) }
        // A step is a call of its own. Inside the loop, each place where a step waits took the whole loop along: 16 MB of program.
        func take(_ step: String) async {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let rest = parts.count > 1 ? parts[1] : ""
            let waiting = model.world.waiting.first
            let current = model.currentWork
            // Where the step is in a film that goes on.
            if let filmed = Shots.filmedFor, parts.first != "wait" { print("film \(filmed) ms: \(step)") }
            switch parts.first ?? "" {
            case "wait":
                try? await Task.sleep(for: .seconds(Double(rest) ?? 1))
            case "now":
                // For whoever watches from outside, and waits for this moment.
                print("now \(rest)")
            case "new":
                // new:agent|folder|what to do
                let fields = rest.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 3 else { break }
                // A fourth part names a file of this Mac that is given along.
                let files = fields.count > 3 ? [URL(fileURLWithPath: fields[3])] : []
                await model.source?.perform(.newWork(agent: fields[0], folder: fields[1], text: fields[2], files: files), on: model)
            case "say":
                if let current { await model.source?.perform(.say(work: current.id, text: rest), on: model) }
            case "allow", "always":
                if let waiting, let need = waiting.state.need { await model.source?.perform(.allow(work: waiting.id, need: need.id, always: parts[0] == "always"), on: model) }
            case "deny":
                if let waiting, let need = waiting.state.need { await model.source?.perform(.deny(work: waiting.id, need: need.id), on: model) }
            case "answer":
                if let waiting, let need = waiting.state.need { await model.source?.perform(.answer(work: waiting.id, question: need.id, text: rest), on: model) }
            case "stop":
                if let current { await model.source?.perform(.stop(work: current.id), on: model) }
            case "start":
                // The button of the bar that says Starfen isn't running here.
                print("start: can \(model.canStart) · \(model.startProblem ?? "no problem")")
                AppDelegate.shared?.startServer()
            case "tell":
                await model.source?.perform(.tell(rest), on: model)
            case "field":
                // What a hand does to the box a message is written in: field:focus, field:drop|/a, field:paste|/a, field:cmdv|/a
                await useField(rest, model: model)
            case "usage":
                // Asks an agent how much of the plan is left, as its row in the list does: usage:claude-code
                model.askUsage(of: rest)
                for _ in 0..<300 where model.askingUsage.contains(rest) || model.world.agent(rest)?.usage.askedAt == nil { try? await Task.sleep(for: .milliseconds(100)) }
                print("usage \(rest): \(model.world.agent(rest).map { told($0.usage, model.clock) } ?? "no such agent")")
            case "attach", "paste", "send", "detach":
                await give(parts[0], rest, model: model)
            case "search":
                for hit in await model.search(rest) { print("hit \(hit.kind.rawValue): \(hit.text) · \(hit.note)") }
            case "atonce":
                await model.source?.perform(.setAtOnce(Int(rest) ?? 2), on: model)
            case "agent":
                // agent:id|on or off
                let fields = rest.split(separator: "|").map(String.init)
                if fields.count == 2 { await model.source?.perform(.setAgentOn(fields[0], fields[1] == "on"), on: model) }
            case "workfolder":
                await model.source?.perform(.addWorkFolder(rest), on: model)
            case "share":
                await model.source?.perform(.setShared(rest.isEmpty ? nil : rest), on: model)
            case "files":
                await useFiles(rest, model: model)
            case "gallery":
                await useGallery(rest, model: model)
            case "skill":
                // What the page of the skills does: skill:add|/a/folder, skill:away|packing, skill:back|<id>, skill:delete|<id>,<id>
                let fields = rest.split(separator: "|").map(String.init), id = fields.last ?? ""
                switch fields.first {
                case "add": await model.source?.perform(.addSkill(URL(fileURLWithPath: id)), on: model)
                case "away": await model.source?.perform(.putSkill(id, away: true), on: model)
                case "back": await model.source?.perform(.putSkill(id, away: false), on: model)
                case "delete": await model.source?.perform(.deleteSkills(id.split(separator: ",").map(String.init)), on: model)
                default: break
                }
                let personal = model.world.personal
                print("skill \(rest): knows \((personal.skills ?? []).map(\.id)) · put away \(personal.skillsAway.map(\.id)) · open \(model.openSkill ?? "-") · word “\(model.word?.text ?? "")”")
            case "trust":
                let fields = rest.split(separator: "|").map(String.init)
                if fields.count == 2, let trust = Trust.allCases.first(where: { $0.title.lowercased() == fields[1] }) { await model.source?.perform(.setTrust(scope: fields[0], trust), on: model) }
            case "plan":
                let fields = rest.split(separator: "|").map(String.init)
                if fields.count == 2 { await model.source?.perform(.setPlan(fields[0], isOn: fields[1] == "on"), on: model) }
            case "effort":
                if let current, let effort = Effort(rawValue: rest) { await model.source?.perform(.setEffort(work: current.id, effort), on: model) }
            case "may":
                if let current, let permissions = Permissions(rawValue: rest) { await model.source?.perform(.setPermissions(work: current.id, permissions), on: model) }
            case "offers":
                // Gives the agent of the open work so many commands of its own, each with a long name and a lot to say: offers:<number>
                if let current, let demo = try? DemoWorld.load(), let long = demo.commands.last, let place = model.world.works.firstIndex(where: { $0.id == current.id }) {
                    model.world.works[place].commands = (0..<(Int(rest) ?? 100)).map { Command("\(long.name)-\($0)", about: long.about) }
                }
            case "rename":
                // Calls the open work something else, as its field does at Return: rename:<name>
                if let current {
                    await model.source?.perform(.renameWork(work: current.id, to: rest), on: model)
                    print("rename: “\(model.world.work(current.id)?.title ?? "")” · word \(model.word?.text ?? "none")")
                }
            case "renaming":
                // Opens the field for the name of the open work: renaming:list, renaming:head or renaming:lane
                if let current { model.startRenaming(current.id, in: rest == "list" ? .list : rest == "lane" ? .lane : rest == "head" ? .head : nil) }
                try? await Task.sleep(for: .milliseconds(500))
                print("renaming: \(model.renaming.map { "\($0.place)" } ?? "nothing") · keys go to \(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nobody") · picked “\((window?.firstResponder as? NSTextView).map { ($0.string as NSString).substring(with: $0.selectedRange()) } ?? "")”")
            case "type":
                // Types words where the keys go right now: type:<words>
                if let editor = window?.firstResponder as? NSTextView {
                    editor.insertText(rest, replacementRange: NSRange(location: NSNotFound, length: 0))
                    try? await Task.sleep(for: .milliseconds(200))
                    print("type: “\(editor.string.prefix(60))”")
                } else {
                    print("type: nobody takes the keys")
                }
            case "composes":
                // Begins letters that aren't settled yet, as an input method for Chinese does: composes:<letters>
                guard let editor = window?.firstResponder as? NSTextView else { print("composes: nobody takes the keys"); break }
                editor.setMarkedText(rest, selectedRange: NSRange(location: (rest as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                try? await Task.sleep(for: .milliseconds(500))
                let seen = editor.enclosingScrollView?.frame.height ?? editor.frame.height
                print("composes: \(editor.string.count) letters · unsettled \(editor.hasMarkedText()) · the words need \(Int(editor.frame.height)) and have \(Int(seen))")
            case "cmd":
                // Presses ⌘ with a letter, as the menu bar hears it: cmd:j. Never ⌘V, which is about the Mac's own clipboard.
                // The letters of the event are worked out from the key, as for a real one: an event made up with letters goes to the wrong item.
                let keys: [String: UInt16] = ["d": 2, "i": 34, "j": 38, "k": 40, "n": 45, "t": 17, ",": 43, "0": 29, "1": 18, "2": 19, "3": 20]
                guard let code = keys[rest], let made = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { break }
                made.flags = .maskCommand
                if let event = NSEvent(cgEvent: made) {
                    let took = NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false
                    try? await Task.sleep(for: .milliseconds(500))
                    print("⌘\(rest.uppercased()): \(took ? "taken" : "not taken") · tab \(model.tab) · \(model.workView) · \(model.workTab)\(model.showsTerminal ? " with the terminal" : "") · overlay \(model.overlay.map { "\($0)" } ?? "none")")
                }
            case "plays-key":
                // The app takes this window for the one with the keys from here on. The Mac's own keys stay where they are.
                if let window { _ = play(window) }
                print("plays-key: keys go to \(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nobody")")
            case "slow-letters":
                // An input method takes so many milliseconds to answer from here on: slow-letters:20
                waitForInputMethod(Double(rest) ?? 20)
            case "waited":
                print("waited: \(waited) times for an input method")
            case "edit":
                await useEditKeys(rest.split(separator: ",").map(String.init), in: window)
            case "menus":
                tellMenus(in: window)
            case "reads":
                giveKeys(toTextWith: rest, in: window)
            case "menu":
                // Picks an item of the menu bar by the beginning of its name, as a click on it does: menu:What It
                for menu in (NSApp.mainMenu?.items ?? []).compactMap(\.submenu) {
                    menu.update()
                    guard let index = menu.items.firstIndex(where: { !rest.isEmpty && $0.title.hasPrefix(rest) }) else { continue }
                    let item = menu.items[index]
                    print("menu “\(item.title)”: key \(item.keyEquivalent) with \(item.keyEquivalentModifierMask.rawValue >> 17) · \(item.isEnabled ? "can be picked" : "is gray") · \(item.state == .on ? "ticked" : "not ticked")")
                    if item.isEnabled { menu.performActionForItem(at: index) }
                    try? await Task.sleep(for: .milliseconds(500))
                    print("menu after: tab \(model.tab) · \(model.workView) · \(model.workTab)\(model.showsTerminal ? " with the terminal" : "") · overlay \(model.overlay.map { "\($0)" } ?? "none") · settings \(model.settingsTab) · files \(model.world.files.place)")
                }
            case "drawer":
                // What runs behind the open work: drawer:on, drawer:off, drawer:stop to end the first of it,
                // drawer:helpers to put made-up helpers beside it, and drawer:end as if the first helper were done.
                if rest == "stop", let current, let task = current.background.first(where: { $0.status == .inProgress }) ?? current.background.first {
                    await model.source?.perform(.stopTask(work: current.id, task: task.id), on: model)
                    try? await Task.sleep(for: .seconds(3))
                } else if rest == "helpers", let current, let source = model.source as? DemoSource {
                    // The made-up day holds still from here on, or it would begin the work anew without them.
                    source.stop()
                    let (words, now) = (source.demo.scenario, model.world.now)
                    model.world.update(current.id) { work in
                        work.background.insert(SideTask(id: "hp1", title: words["work.helper"], detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-130), kind: .agent), at: 0)
                        work.background.append(SideTask(id: "hp3", title: words["commands.second_about"], detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-40), kind: .agent))
                    }
                } else if rest == "end", let current, let helper = current.background.first(where: \.isHelper) {
                    model.world.update(current.id) { $0.background.removeAll { $0.id == helper.id } }
                } else {
                    model.showsTerminal = rest != "off"
                }
                print("drawer: \(model.showsTerminal ? "open" : "shut") · \(model.currentWork?.background.map { "\($0.title) \($0.kind?.rawValue ?? "-") \($0.status.rawValue)" } ?? [])")
            case "mays":
                // How far the agent of the open work may go, and whether that waits for its next turn.
                let open = model.currentWork
                print("may \(open?.permissions.rawValue ?? "-")\(open?.waitsForTurn == true ? " from the next turn" : "") · behind \(open?.behind.map { $0.title } ?? [])")
            case "list":
                // The list of work as it stands, what is archived, and what stands side by side.
                let sorted = model.board.sorted
                for (name, works) in sorted.folders.map({ ($0.name, $0.works) }) + [("archived", sorted.archived), ("needs you", model.world.waiting.map(\.id))] {
                    print("\(name): \(works.compactMap(model.world.outline).map { "“\($0.title)” \($0.line(model.clock))\(model.unseen.contains($0.id) ? " (new)" : "")" })")
                }
                print("columns: \(model.board.standing.works.compactMap { model.world.outline($0)?.title }) · \(model.workView)\(model.board.showsHistory ? " · history" : "") · looks at \(model.currentWork?.title ?? "-") · keys in \(model.typingIn.flatMap { model.world.outline($0)?.title } ?? model.typingIn ?? "-") (asked for \(model.focus ?? "-")) · told \(model.board.told?.title ?? "-") · asks \(model.overlay == .sure ? model.board.asks?.title ?? "-" : "-")")
            case "archive", "delete":
                // As the menu of a row does: archive:<title>, archive for the open one, delete:<title>. What it asks is answered with sure.
                guard let id = rest.isEmpty ? model.currentOutline?.id : model.world.outlines(where: { $0.title.contains(rest) }).first?.id else { break }
                if parts[0] == "archive" { model.board.archive([id]) } else { model.board.delete([id]) }
                try? await Task.sleep(for: .milliseconds(600))
            case "sure":
                if model.overlay == .sure { model.board.isSure() }
                try? await Task.sleep(for: .milliseconds(600))
            case "undo":
                model.board.takeBack()
                try? await Task.sleep(for: .milliseconds(600))
            case "history":
                model.board.showHistory(rest != "off")
                try? await Task.sleep(for: .milliseconds(600))
                for one in model.world.history(model.board.sorted.archived) { print("history: “\(one.title)” \(one.folder.isEmpty ? "-" : one.folder)\(one.isOurs ? "" : " (another app)")") }
            case "goes":
                // Chooses where the work goes that waits for a yes, as the menu on its card does: goes:~/shop, or goes: for a new folder
                let waiting = model.world.personal.thread.lazy.compactMap { if case .handoff(let handoff) = $0.kind, handoff.asksWhere { handoff } else { nil } }.first
                if let waiting { model.handoffFolders[waiting.work] = rest }
                try? await Task.sleep(for: .milliseconds(600))
                print("goes: \(waiting.map { "from “\($0.folder)” to “\(rest)”, which is \(model.world.machine.takesWork(in: rest) ? "open" : "not open")" } ?? "nothing waits")")
            case "folders":
                // The folders that work got from Starfen, and how long they stay. keep, let, or nothing before the number of one
                await model.source?.perform(.lookAtOwnFolders, on: model)
                let fields = rest.split(separator: "|").map(String.init)
                if fields.count == 2, let one = model.ownFolders?[safe: Int(fields[1]) ?? 0] { await model.source?.perform(.keepOwnFolder(work: one.id, fields[0] == "keep"), on: model) }
                if fields.count == 1, let days = Int(fields[0]) { await model.source?.perform(.setTidying(Tidying(isOn: days > 0, days: max(1, days))), on: model) }
                print("folders: \(model.world.machine.tidying.map { "\($0)" } ?? "never cleared") · \(model.ownFolders?.map { "“\($0.name)” \($0.about(model.clock))" } ?? [])")
            case "beside":
                // Goes to all columns, or back to one: beside:on, beside:off. beside:close closes the one that is looked at, beside:back leaves its changes.
                switch rest {
                case "close": (model.currentOutline?.id).map(model.board.close)
                case "back": model.board.goBackToTalk()
                default: model.board.turn(to: rest == "off" ? .one : .beside)
                }
                try? await Task.sleep(for: .milliseconds(700))
            case "ahead":
                // When the plans come in so many days from today, as the calendar asks: ahead:42
                let start = model.clock.calendar.startOfDay(for: model.world.now)
                let time = DateInterval(start: start, duration: (Double(rest) ?? 42) * 86400)
                model.calendarShows = time
                await model.source?.perform(.lookAhead(time), on: model)
                for plan in model.world.personal.plans {
                    print("ahead: “\(plan.title)” \(plan.isOn ? "on" : "off") · \(plan.times.count) times · \(plan.times.prefix(3).map { "\(model.clock.shortDay($0)) \(model.clock.time($0))" })")
                }
            case "select":
                // Opens a piece of work by a part of its title, or by its place in the list: select:#3
                let works = model.world.works
                if let place = Int(rest.dropFirst()), rest.hasPrefix("#") {
                    if works.indices.contains(place) { model.open(works[place].id) }
                } else if let work = works.first(where: { $0.title.contains(rest) }) { model.open(work.id) }
            case "arrive-list":
                // How long it takes until there is a list, until the work in front was read, and until all of the list is there.
                let began = Date()
                let passed = { Int(Date().timeIntervalSince(began) * 1000) }
                while model.world.works.isEmpty, passed() < 30000 { try? await Task.sleep(for: .milliseconds(5)) }
                let first = (passed(), model.world.works.count)
                while model.currentOutline?.isSketch != false, passed() < 30000 { try? await Task.sleep(for: .milliseconds(5)) }
                let read = passed()
                var all = (first.0, first.1), quietSince = Date()
                while Date().timeIntervalSince(quietSince) < 3 {
                    try? await Task.sleep(for: .milliseconds(5))
                    if model.world.works.count != all.1 { (all, quietSince) = ((passed(), model.world.works.count), Date()) }
                }
                print("a list after \(first.0) ms with \(first.1), the work in front read after \(read) ms, all \(all.1) after \(all.0) ms")
            case "read":
                // Waits until the work that is open was read, and tells how long that took.
                let began = Date()
                while model.currentOutline?.isSketch == true, Date().timeIntervalSince(began) < 10 { try? await Task.sleep(for: .milliseconds(5)) }
                let outlines = model.world.works.count { $0.isSketch }
                print("read: \(Int(Date().timeIntervalSince(began) * 1000)) ms · \(model.currentWork?.items.count ?? 0) items · \(outlines) others weren't read")
            case "get":
                // Asks the server for something as it is, and tells how much came or what went wrong.
                guard let client = (model.source as? LiveSource)?.client else { break }
                do {
                    let answer = try await client.raw("GET", rest)
                    print("get \(rest): \(answer.status), \(answer.body.count) bytes")
                } catch {
                    print("get \(rest): \(error)")
                }
            case "earlier":
                // Reads further back in the work that is open, as coming near the beginning of its stream does: earlier, or earlier:20
                for _ in 0..<(Int(rest) ?? 1) {
                    guard let current = model.currentWork, current.hasEarlier else { break }
                    let began = Date()
                    await model.source?.perform(.showEarlier(work: current.id), on: model)
                    let now = model.world.work(current.id), took = Date().timeIntervalSince(began) * 1000
                    print("earlier: \(current.items.count) → \(now?.items.count ?? 0) items in \(took.formatted(.number.precision(.fractionLength(1)))) ms · more before that: \(now?.hasEarlier ?? false)")
                    try? await Task.sleep(for: .milliseconds(50))
                }
            case "back":
                // Looks at the changes since the first point of the work that is open.
                if let current, let point = current.checkpoints.first {
                    model.rewindTo = point.id
                    await model.source?.perform(.lookBack(work: current.id, to: point.id), on: model)
                }
            case "rewind":
                // Goes back to the point that is looked at, as the button under Changes does.
                if let current, let point = current.point(picked: model.rewindTo) {
                    await model.source?.perform(.rewind(work: current.id, to: point.id), on: model)
                }
            case "invite":
                await model.source?.perform(.invite(.cantManage), on: model)
                try? await Task.sleep(for: .seconds(1))
                print("invitation: \(model.invitation.map { "\($0.code) · \($0.link) · \($0.minutes) min" } ?? "none")")
            case "approve":
                // Waits for a device that sent the code, says what it shows, and lets it in.
                for _ in 0..<40 where model.pairing == nil { try? await Task.sleep(for: .milliseconds(500)) }
                guard let pairing = model.pairing else {
                    print("pairing: nobody asked")
                    break
                }
                print("pairing: \(pairing.name) (\(pairing.system)) shows \(pairing.code) · \(pairing.would)")
                await model.source?.perform(.allowPairing(pairing.id), on: model)
            case "uninvite":
                await model.source?.perform(.cancelInvite, on: model)
            case "browser":
                await model.source?.perform(.openInBrowser, on: model)
            case "remove":
                // Takes the key of the first device that is called so, and isn't this one.
                if let device = model.world.devices.first(where: { !$0.isHere && $0.note != "this Mac" && ($0.name.contains(rest) || $0.id == rest) }) {
                    await model.source?.perform(.removeDevice(device.id), on: model)
                    print("removed: \(device.id.prefix(8))… · left \(model.world.devices.count - 1)")
                } else {
                    print("removed: nobody is called that")
                }
            case "screen":
                // Uses the live screen as a hand would: screen:<what>|<with>. Places are parts of the screen, from its upper left.
                await useScreen(rest, window: window, model: model)
            case "hands":
                // Whether it gives work to the others by itself: hands:on|off.
                await model.source?.perform(.setHandsOver(rest != "off"), on: model)
                print("hands: it hands work over by itself \(model.world.personal.handsOver)")
            case "power":
                // Turns the Personal Agent's computer on or off: power:on, power:off
                model.perform(.computerPower(on: rest != "off"))
            case "making":
                // Its computer is being made, and stays this far: making:0 while nobody knows how far, making:45
                (model.tab, model.fenView) = (.fen, .computer)
                model.world.computer?.power = .preparing
                model.world.computer?.progress = (Double(rest) ?? 0) / 100
                model.world.computer?.doing = DemoWorld.making(Int(rest) ?? 0)
            case "desk":
                // Opens the settings of its computer at one of their parts, and says how it stands: desk:size|folders|copies|system
                if let tab = ComputerTab(rawValue: rest) { (model.computerTab, model.overlay) = (tab, .computer) }
                try? await Task.sleep(for: .milliseconds(600))
                let has = model.world.computer
                let asks = model.computerAsk.map { " · asks \($0 == .delete ? "delete" : "back")" } ?? ""
                print("desk: \(has.map { "“\($0.name)” \($0.size.words) \($0.diskGB) GB · copies \($0.copyPlan.isOn ? "at \($0.copyPlan.at)" : "off") for \($0.copyPlan.days) days · \($0.folders.count) folders" } ?? "none")\(asks)")
            case "sheet":
                // Its computer's screen over the window, and how it stands: sheet:show|hide|step (the agent is at it)|between|rest|say
                switch rest {
                case "show": model.showScreen()
                case "hide": model.overlay = nil
                case "step":
                    model.world.personal.mood = .working
                    model.talkStep = Step(type: "computer", about: "Look at the screen", isNow: true)
                case "between": model.talkStep = nil
                case "rest": (model.talkStep, model.world.personal.mood) = (nil, .resting)
                default: break
                }
                try? await Task.sleep(for: .milliseconds(600))
                let has = model.world.computer
                print("sheet: \(model.overlay == .screen ? "shown" : "hidden") · \(model.glance?.rawValue ?? "nothing to look at") · turn \(has?.turn.rawValue ?? "none") · \(has.map { FenComputer.told($0.power) } ?? "no computer") · drop \(model.dropPlace.map { "\(Int($0.width))×\(Int($0.height))" } ?? "not there")")
            case "awake":
                // Holds the Mac awake the way the app does while agents work, to be looked at from outside.
                habits.keepAwake(rest == "on")
                print("awake: \(habits.isKeepingAwake) · at login: \(habits.startsAtLogin)")
            case "pick":
                if let session = model.world.sessions.first(where: { $0.title.contains(rest) || $0.id == rest }) ?? (rest.isEmpty ? model.world.sessions.first : nil) {
                    model.perform(.pickUp(session))
                    try? await Task.sleep(for: .seconds(2))
                }
            case "arrive":
                // The first pages of the made-up owner, at one of them: arrive:agents|mind|sources|reading|you
                if let demo = try? DemoWorld.load(), let page = Arrival.Page.allCases.first(where: { "\($0)" == rest }) { model.arrival = Demo.arrival(demo, at: page) }
            case "overlay":
                // Opens a panel over the window, or closes the one that is open: overlay:sky, overlay:
                model.overlay = Overlay(rawValue: rest)
            case "devices":
                // The Devices page: `devices` tells how it is, and `devices:click <name>` clicks one first.
                if model.overlay != .machine || model.settingsTab != .devices {
                    (model.settingsTab, model.overlay) = (.devices, .machine)
                    try? await Task.sleep(for: .seconds(6))
                }
                let fields = rest.split(separator: "|").map(String.init), words = fields.first?.split(separator: " ", maxSplits: 1).map(String.init) ?? []
                if words.count == 2, let window, let high = window.contentView?.frame.height, let scene = DeviceScene.shown {
                    guard let one = scene.wall.panes.first(where: { $0.id == words[1] || scene.known[$0.id]?.name == words[1] }) else {
                        print("devices \(rest): nobody is called that")
                        break
                    }
                    if words[0] == "click" { await press(at: CGPoint(x: scene.origin.x + one.x, y: high - scene.origin.y - one.y), in: window) }
                    try? await Task.sleep(for: .milliseconds(700))
                }
                print("devices \(rest): " + (DeviceScene.shown?.told() ?? "the page isn’t shown") + " · model picked \(model.pickedDevice ?? "-") · leaving \(model.leavingDevice ?? "-") · invitation \(model.invitation?.scope.title ?? "-") · pairing \(model.pairing?.name ?? "-")")
            case "reach":
                // How this Mac is reached: `reach` tells it. reach:open goes to the page, reach:network and reach:tailscale press a switch, reach:too the button
                // beside one, reach:yes and reach:no answer the card, reach:near and reach:far choose a way for a new device. Any other word is one of `Scenes.reach`.
                switch rest {
                case "", "state": break
                case "open": (model.settingsTab, model.overlay) = (.mac, .machine)
                case "network": model.turnNetwork(model.world.machine.network?.isOn != true)
                case "too": model.turnNetwork(true)
                case "add": (model.settingsTab, model.overlay) = (.devices, .machine); model.perform(.invite(.cantManage))
                case "near", "far": model.perform(.invite(model.invitation?.scope ?? .cantManage, by: rest == "near" ? .nearby : .anywhere))
                case "tailscale": model.perform(.setReachable(!model.world.machine.tailscale.isOn))
                case "yes": model.answerNetworkAsk(true)
                case "no": model.answerNetworkAsk(false)
                default: if model.isDemo, let demo = try? DemoWorld.load() { Scenes.reach(model, rest, in: demo) }
                }
                try? await Task.sleep(for: .milliseconds(1400))
                let machine = model.world.machine, invited = model.invitation
                let near = machine.network.map { "\($0.isOn ? "on" : "off") · \($0.standing)" } ?? "not told"
                let page = model.overlay == .machine ? "\(model.settingsTab)" : "closed"
                print("reach \(rest): network \(near) · tailscale \(machine.tailscale.isOn ? "on" : "off") · \(machine.tailscale.standing) · asks \(model.networkAsk.map { "\($0)" } ?? "nothing") · settings \(page) · watched \(model.watchesReach)")
                if let invited { print("reach \(rest): code for \(invited.way(on: machine).map { "\($0)" } ?? "no way that is on") · only here \(invited.isOnlyHere) · ways \(machine.ways)") }
            case "update":
                // The update of the app: `update` tells how it stands, and `update:<what>` does something first, as a click would.
                let updates = model.updates
                switch rest {
                case "try": if let demo = try? DemoWorld.load() { updates.takes(UpdateRehearsal(release: demo.release)) }
                case "open": updates.isOpen.toggle()
                case "look": updates.does(.look)
                case "load": updates.does(.load)
                case "cancel": updates.does(.cancel)
                case "hide": updates.does(.hide)
                case "restart": updates.does(.restart)
                case "now": updates.does(.restartNow)
                case "seen": updates.does(.seen)
                case "new": updates.does(.whatsNew)
                case "auto": updates.sets(automatic: true)
                default: break
                }
                let update = updates.update, busy = updates.atWork.count, row = update.row(atWork: busy, clock: model.clock)
                let card = updates.isOpen ? update.card(atWork: busy, clock: model.clock, hasServer: model.isHere)?.title ?? "none" : "closed"
                let choices = row.choices.map(\.words).joined(separator: ", ")
                print("update \(rest): \(update.stage) · drop \(update.drop(atWork: busy)?.words ?? "-") · card \(card) · row \(row.title) / \(row.about) [\(choices)] · at work \(busy) · by itself \(update.isAutomatic) · overlay \(model.overlay.map { "\($0)" } ?? "-")")
            case "crowd":
                // More work than the Sky has places for, and more devices.
                if let demo = try? DemoWorld.load() { Scenes.crowd(model, words: demo.scenario) }
            case "pile":
                // Lays a pile of the Sky out as a list, or folds it: pile:upperLeft, pile:. And says what the Sky has where: pile:?
                if rest != "?" { model.skyPile = SkyMap.Slot(rawValue: rest) }
                let map = SkyMap(world: model.world)
                print("sky: \(map.places.map { "\($0.slot.rawValue) \($0.standing.rawValue) \($0.count)" }.joined(separator: " · ")) · open \(model.skyPile?.rawValue ?? "none") · tab \(model.tab) · overlay \(model.overlay.map { "\($0)" } ?? "none")")
            case "askfolder":
                // Asks for a folder of the other computer as the places outside of new work do: askfolder:/Users/mia
                model.folderAsk = AppModel.FolderAsk(prompt: "Work may go here", message: "A folder that \(model.world.personal.name) may give work in") { print("chosen: \($0)") }
                model.farFolder = rest.isEmpty ? model.world.machine.home : rest
            case "farfolders":
                // Looks into a folder of the other computer, to choose where new work begins: farfolders:/Users/mia
                model.farFolder = rest.isEmpty ? nil : rest
            case "look":
                // How the Personal Agent looks here: look, or look:thinking to put it in a mood first.
                if !rest.isEmpty {
                    model.world.personal.mood = Mood(rawValue: rest)
                    try? await Task.sleep(for: .seconds(2))
                }
                let made = model.looks.frames.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value.images.count) frames in \($0.value.bytes / 1000) kB covering \(Int($0.value.covers * 100))%" }
                print("look: \(model.looks.look == nil ? "its emoji" : "drawn") · \(model.world.personal.mood.rawValue) · \(made.joined(separator: ", "))")
                // The moment that each place in the window shows, twice, to see that the rounds go on.
                let moments = { () -> [Int] in
                    (window?.contentView.map { views(of: FaceView.self, in: $0) } ?? []).map { $0.moment ?? -1 }
                }
                let first = moments()
                try? await Task.sleep(for: .milliseconds(700))
                print("rounds: \(first.count) played · at \(first) and then at \(moments())")
            case "wear":
                // The agent draws itself: wear for the look of the made-up one, or wear:/a/picture.svg for another.
                let svg = rest.isEmpty ? (try? DemoWorld.load())?.scenario["agent.look"] : try? String(contentsOfFile: rest, encoding: .utf8)
                print("wear: \(await model.looks.wear(["svg": .string(svg ?? "")]).prefix(160))")
            case "island":
                // The pointer comes to the Island, or goes from it: island:on, island:off
                model.isIslandHovered = rest == "on"
                print("island \(rest): \(model.island.name), on the screen \(NSApp.windows.first { $0 is IslandPanel }?.isVisible ?? false)")
            case "islandaway":
                // A click in another app, so many points under the Island: islandaway:60
                print("islandaway \(rest): \(AppDelegate.shared?.island?.clickElsewhere(under: Double(rest) ?? 0) ?? "no Island")")
            case "islandclick":
                // Clicks on the Island at a place from the lower left of its window, which is 920 by 460: islandclick:<x>,<y>
                let place = rest.split(separator: ",").compactMap { Double($0) }
                guard place.count == 2, let island = AppDelegate.shared?.island else { print("islandclick: no Island"); break }
                // The real pointer is elsewhere, and would close it.
                let hold = Task { while !Task.isCancelled { model.isIslandHovered = true; try? await Task.sleep(for: .milliseconds(40)) } }
                defer { hold.cancel() }
                try? await Task.sleep(for: .milliseconds(900))
                print("islandclick \(rest): \(await island.click(at: CGPoint(x: place[0], y: place[1]))) · tab \(model.tab) · page \(model.fenView) · focus \(model.focus ?? "-")")
            case "islandswipe":
                print("islandswipe: \(AppDelegate.shared?.island?.swipe() ?? "no Island")")
            case "atwork":
                // So many work at once: atwork:2
                for index in model.world.works.indices { model.world.works[index].state = index < (Int(rest) ?? 2) ? .working(doing: "Editing", progress: nil) : .idle }
                print("atwork: the Island shows \(model.island.name)")
            case "islandtypes":
                print("islandtypes: \(AppDelegate.shared?.island?.write(rest) ?? "no Island")")
            case "mood":
                // It is in this mood from now on, and nothing waits for that.
                model.world.personal.mood = Mood(rawValue: rest)
            case "feel":
                // It says how it is, by a name of its own.
                print("feel: \(model.looks.say(["state": .string(rest)]))")
            case "command":
                // What the box sends when it holds a command of the app's own: command:/theme, or command:/effort high
                model.send(rest, to: model.tab == .fen ? nil : current?.id)
                try? await Task.sleep(for: .milliseconds(600))
                let open = model.currentWork
                print("command \(rest): sky \(model.sky.rawValue) · tab \(model.tab) · work tab \(model.workTab)\(model.showsTerminal ? " with the terminal" : "") · renaming \(model.renaming.map { "\($0.place)" } ?? "nothing") · overlay \(model.overlay.map { "\($0)" } ?? "none") · model \(open?.model ?? "-") · effort \(open?.effort.rawValue ?? "-") · may \(open?.permissions.rawValue ?? "-") · word \(model.word?.text ?? "none")")
            case "hand":
                // What a drop on the Island or “Give to” in Files does: hand:fen|/a, hand:work|/a, hand:agent:claude-code|/a
                let fields = rest.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                let files = fields.dropFirst().map { URL(fileURLWithPath: $0) }
                if fields.first == "fen" { model.hand(files, to: .personal) }
                if fields.first == "work", let current { model.hand(files, to: .work(current.id)) }
                if let agent = fields.first, agent.hasPrefix("agent:") { model.hand(files, to: .agent(String(agent.dropFirst(6)))) }
                try? await Task.sleep(for: .milliseconds(1200))
                print("hand: tab \(model.tab) · focus \(model.focus ?? "-") · fen box \(model.attachments(in: AppModel.fenBox).map(\.name)) · work box \(current.map { model.attachments(in: $0.id).map(\.name) } ?? [])")
            case "stoptalk":
                // Stops what the Personal Agent is at, as the button of its box does.
                await model.source?.perform(.stopTalk, on: model)
                try? await Task.sleep(for: .milliseconds(600))
                print("stoptalk: \(model.world.personal.mood.rawValue) · \(model.world.personal.thread.count) said")
            case "draft":
                // Writes into the box of what is open, as typing does, and gives it the keys: draft:/pa
                if model.tab == .fen {
                    model.fenDraft = rest
                    model.focus = "fen"
                } else if let current {
                    model.drafts[current.id] = rest
                    model.focus = current.id
                }
                try? await Task.sleep(for: .milliseconds(500))
            case "elsewhere":
                // The open work runs in a terminal instead: elsewhere:working, :waiting, :idle or :over
                if let current { model.world.update(current.id) { Scenes.putElsewhere(&$0, rest) } }
            case "go-on":
                if let current { await model.source?.perform(.goOn(work: current.id), on: model) }
            case "style":
                // How the app looks: style:day, style:system, style:glass=0.2, style:aurora=0.4, style:still, style:usual
                let fields = rest.split(separator: "=").map(String.init)
                if let mode = Appearance.Mode(rawValue: rest) {
                    model.choose(mode)
                } else if fields.count == 2, let value = Double(fields[1]) {
                    if fields[0] == "glass" { model.appearance.glass = value } else if fields[0] == "aurora" { model.appearance.aurora = value }
                } else if rest == "still" {
                    model.appearance.moves = false
                } else if rest == "usual" {
                    model.appearance = .usual
                }
                // It is kept once the hand rests.
                try? await Task.sleep(for: .milliseconds(700))
                let look = model.appearance
                print("wear \(rest): \(look.mode.rawValue) · glass \(look.glass) · aurora \(look.aurora) · moves \(look.moves) · sky \(model.sky.rawValue) · still \(model.isSkyStill)")
            case "focus":
                // Makes the window the one that takes the Mac's keys, though the app stays in the back. What the user types
                // elsewhere would come in here, so this only happens while nobody is at the Mac.
                let quiet = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .init(rawValue: ~0) ?? .keyDown)
                guard quiet > 300 else { print("focus: somebody is at the Mac, so their keys stay where they are"); break }
                NSApp.setActivationPolicy(.accessory)
                window?.makeKey()
                try? await Task.sleep(for: .milliseconds(300))
                print("focus: key window \(window?.isKeyWindow ?? false) · keys go to \(window?.firstResponder.map { String(describing: type(of: $0)) } ?? "nobody")")
            case "nobody":
                // Takes the keys from whoever has them, to see who gets them with the next click.
                window?.makeFirstResponder(nil)
            case "besidewords":
                await clickBesideWords()
            case "caret":
                let editor = window?.firstResponder as? NSTextView
                print("caret: key window \(window?.isKeyWindow ?? false) · \(editor.map { "\($0.selectedRange()) in “\($0.string.prefix(40))”" } ?? "nobody types")")
            case "editor":
                // Tells how wide the field with the keys is, with all that lies in it down to the lines of its words.
                guard let editor = window?.firstResponder as? NSTextView, let lines = editor.textContainer else { print("editor: nobody types"); break }
                let views = Array(sequence(first: editor as NSView) { $0 is NSTextField ? nil : $0.superview }).reversed()
                let sizes = views.map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " › ")
                print("editor: \(sizes) · lines \(Int(lines.size.width)), following \(lines.widthTracksTextView)")
            case "print":
                show(model)
            case "scroll":
                // scroll:<points>, or scroll:<points>|<x>,<y> for a place in the window, from its lower left.
                let fields = rest.split(separator: "|").map(String.init)
                let place = fields.count > 1 ? fields[1].split(separator: ",").compactMap { Double($0) } : []
                scroll(by: Double(fields.first ?? "") ?? 0, at: place.count == 2 ? CGPoint(x: place[0], y: place[1]) : nil)
            case "key":
                // Presses a key in the window: key:esc, key:return, key:shift+return or key:held+return. Prints what it shows then.
                let codes: [String: (UInt16, String)] = [
                    "esc": (53, "\u{1B}"), "return": (36, "\r"), "tab": (48, "\t"), "up": (126, "\u{F700}"), "down": (125, "\u{F701}"),
                    "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "enter": (76, "\u{3}"),
                ]
                let names = rest.split(separator: "+").map(String.init)
                let with: [String: NSEvent.ModifierFlags] = ["shift": .shift, "option": .option, "control": .control, "enter": .numericPad]
                if let (code, characters) = codes[names.last ?? ""], let window, let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .init(names.compactMap { with[$0] }), timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: names.contains("held"), keyCode: code
                ) {
                    let holder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nobody"
                    // By the queue of events, as a real one comes: sent from here, nothing else could go on in the middle of it.
                    NSApp.postEvent(event, atStart: false)
                    try? await Task.sleep(for: .milliseconds(400))
                    print("key \(rest) went to \(holder) · key window \(window.isKeyWindow) · \(model.currentWork?.state.line ?? "no work")")
                    let written = model.tab == .fen ? model.fenDraft : (model.currentWork.flatMap { model.drafts[$0.id] } ?? "")
                    print("key \(rest): overlay \(model.overlay.map { "\($0)" } ?? "none") · folder card \(model.folderAsk == nil ? "closed" : "open") · folder list \(model.farFolder == nil ? "closed" : "open") · box “\(written)”")
                }
            case "click":
                // Clicks in the window at click:<x>,<y>[,<ms held>[,<times>]], from its lower left. Says what was under it, and the tab after.
                let place = rest.split(separator: ",").compactMap { Double($0) }
                guard place.count > 1, let window, let content = window.contentView else {
                    print("click \(rest): no window among \(NSApp.windows.map { "\(type(of: $0)) “\($0.title)” \($0.isVisible ? "shown" : "hidden")" })")
                    break
                }
                let point = CGPoint(x: place[0], y: place[1])
                let under = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
                await press(at: point, in: window, times: place.count > 3 ? Int(place[3]) : 1, held: place.count > 2 ? Int(place[2]) : 50)
                try? await Task.sleep(for: .milliseconds(400))
                print("click \(rest): on \(under.map { String(describing: type(of: $0)) } ?? "nothing") · tab \(model.tab) · page \(model.fenView)\(model.fenView == .mind ? " › \(model.mindTab)" : "") · work \(model.currentWork?.title ?? "-") · files \(model.desk.beside.map(\.entry.name)) · overlay \(model.overlay.map { "\($0)" } ?? "none") · keys go to \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nobody") · selected \((window.firstResponder as? NSTextView)?.selectedRange() ?? NSRange())")
            case "over":
                // Brings the pointer to a place, as far as what is there is told: over:<x>,<y>
                let place = rest.split(separator: ",").compactMap { Double($0) }
                guard place.count == 2, let window else { break }
                hover(at: CGPoint(x: place[0], y: place[1]), in: window)
                try? await Task.sleep(for: .milliseconds(300))
            case "at":
                // Moves the window, so that the pointer is at this place of it, wherever the user left it: at:<x>,<y>
                let place = rest.split(separator: ",").compactMap { Double($0) }
                guard place.count == 2, let window else { break }
                let pointer = NSEvent.mouseLocation
                window.setFrameOrigin(NSPoint(x: pointer.x - place[0], y: pointer.y - place[1]))
                hover(at: CGPoint(x: place[0], y: place[1]), in: window)
                try? await Task.sleep(for: .milliseconds(500))
            case "pull":
                // Presses at one place of the window, and lets go at another, after so many milliseconds: pull:400,54|440,54|900
                let fields = rest.split(separator: "|").map { $0.split(separator: ",").compactMap { Double($0) } }, ends = fields.prefix(2)
                guard ends.count == 2, ends.allSatisfy({ $0.count == 2 }), let window else { break }
                let time = fields.count > 2 ? fields[2].first ?? 100 : 100
                await pull(from: CGPoint(x: ends[0][0], y: ends[0][1]), to: CGPoint(x: ends[1][0], y: ends[1][1]), in: window, for: time)
                print("pull \(rest): selected “\((window.firstResponder as? NSTextView).map { ($0.string as NSString).substring(with: $0.selectedRange()) } ?? "")”")
            case "drag":
                // Presses at the first place, goes over the others with the button down, so long for each, and holds: drag:120,480|120,300|400
                let fields = rest.split(separator: "|").map { $0.split(separator: ",").compactMap { Double($0) } }
                guard let window else { break }
                await drag(over: fields.filter { $0.count == 2 }.map { CGPoint(x: $0[0], y: $0[1]) }, in: window, for: fields.last { $0.count == 1 }?.first ?? 300)
                try? await Task.sleep(for: .milliseconds(100))
                print("drag \(rest): \(model.board.drag.map { "\($0.held) → \($0.aim)" } ?? "nothing") · \(model.board.isBeside ? "columns \(model.board.shown.works.compactMap { model.world.outline($0)?.title })" : "one alone")")
            case "drop":
                if let window { drop(in: window) }
                try? await Task.sleep(for: .milliseconds(Int(rest) ?? 600))
                print("drop: \(model.board.drag.map { "still \($0)" } ?? "let go")")
            case "sideways":
                // Two fingers go sideways: sideways:<points each time>|<times>|<x>,<y>
                let fields = rest.split(separator: "|").map { $0.split(separator: ",").compactMap { Double($0) } }
                guard fields.count == 3, fields[2].count == 2, let window else { break }
                await swipe(sideways: fields[0][0], times: Int(fields[1][0]), at: CGPoint(x: fields[2][0], y: fields[2][1]), in: window, over: model.board.stage)
                try? await Task.sleep(for: .milliseconds(300))
                print("sideways: \(model.board.stage?.told ?? "no columns")")
            case "clicks":
                // Two clicks, so many milliseconds apart, as of a hand that knows the way: clicks:91,621|448,700|100
                let fields = rest.split(separator: "|").map(String.init), places = fields.prefix(2).map { $0.split(separator: ",").compactMap { Double($0) } }
                guard fields.count == 3, places.allSatisfy({ $0.count == 2 }), let window else { break }
                await press(at: CGPoint(x: places[0][0], y: places[0][1]), in: window)
                try? await Task.sleep(for: .milliseconds(Int(fields[2]) ?? 0))
                await press(at: CGPoint(x: places[1][0], y: places[1][1]), in: window)
                try? await Task.sleep(for: .milliseconds(700))
                print("clicks \(rest): tab \(model.tab) · page \(model.fenView)\(model.fenView == .mind ? " › \(model.mindTab)" : "")")
            case "bar":
                // Goes to every page, and tells on which of them something lies over the bar and takes its clicks.
                await lookOverBar(model)
            case "size":
                let sides = rest.split(separator: "x").compactMap { Double($0) }
                if sides.count == 2 { window?.setContentSize(NSSize(width: sides[0], height: sides[1])) }
            case "side":
                // Hides the list, or shows it, and turns back after so many milliseconds: side:100
                model.toggleSidebar()
                try? await Task.sleep(for: .milliseconds(Int(rest) ?? 100))
                model.toggleSidebar()
            case "stretch":
                // Drags the window's corner out and in again, sixty times a second: stretch:<points each time>|<times>
                let fields = rest.split(separator: "|").compactMap { Double($0) }
                guard let window, let size = window.contentView?.frame.size, let points = fields.first, fields.count > 1 else { break }
                let times = Int(fields[1])
                for time in 1...times {
                    let far = points * Double(min(time, times - time))
                    window.setContentSize(NSSize(width: size.width + far, height: size.height + far * 0.6))
                    window.displayIfNeeded()
                    try? await Task.sleep(for: .milliseconds(16))
                }
            case "count":
                // How much of the open work, and of the talk, is read: where it begins, and whether more came before.
                if let id = model.selectedWork, let work = model.world.work(id) {
                    print("count: \(work.items.count) items · \(work.items.first?.id ?? "-") … \(work.items.last?.id ?? "-") · earlier \(work.hasEarlier) · reading \(model.readingEarlier.contains(id)) · points \(work.checkpoints.count) · changes \(work.changes.count)")
                }
                let talk = model.world.personal
                print("talk: \(talk.thread.count) said · \(talk.thread.first?.id ?? "-") … \(talk.thread.last?.id ?? "-") · earlier \(talk.hasEarlier)")
            case "short":
                // What happens when the Mac runs short of memory, and what the app takes of it then.
                NotificationCenter.default.post(name: Memory.isShort, object: nil)
                try? await Task.sleep(for: .milliseconds(300))
            case "stores":
                if let layer = window?.contentView?.superview?.layer ?? window?.contentView?.layer { Painter.stores(of: layer) }
            case "views":
                // How many views there are to walk through for each layout, and what they are.
                let all = window?.contentView.map { views(of: NSView.self, in: $0) } ?? []
                let kinds = Dictionary(grouping: all) { String(String(describing: type(of: $0)).prefix(44)) }.sorted { $0.value.count > $1.value.count }
                print("views: \(all.count) · " + kinds.prefix(12).map { "\($0.value.count) \($0.key)" }.joined(separator: " · "))
            case "scrolls":
                if let window, let content = window.contentView {
                    let fits = content.fittingSize
                    print("window: \(Int(window.frame.width))x\(Int(window.frame.height)) · content \(Int(content.frame.origin.y))+\(Int(content.frame.height)) · fits \(Int(fits.width))x\(Int(fits.height)) · safe top \(Int(content.safeAreaInsets.top))")
                    // The dimming behind a panel fills what the window's views were given: its frame is theirs.
                    for dim in views(of: Scrim.Dim.self, in: content) {
                        let frame = dim.convert(dim.bounds, to: nil)
                        print("dim: \(frame.origin.x),\(frame.origin.y) \(frame.width)x\(frame.height)")
                    }
                }
                // Where the window's tall scroll views really are, as AppKit has them.
                for scroll in scrollViews(in: window?.contentView) where (scroll.documentView?.frame.height ?? 0) > scroll.contentView.bounds.height + 1 {
                    let clip = scroll.contentView
                    let tall = scroll.documentView?.frame.height ?? 0
                    let below = tall - clip.bounds.height - clip.bounds.origin.y
                    print("scrolls: \(Int(scroll.frame.width))x\(Int(scroll.frame.height)) at \(Int(clip.bounds.origin.y)) of \(Int(tall)) · below \(Int(below))")
                }
            case "full":
                // Fills the screen with the window, or puts it back: full:on, full:off. Only while nobody is at the Mac.
                await fill(window, rest == "on")
            case "row":
                // As if the window filled the screen, and the pointer went to its top or away from there: row:on, row:off
                model.isFullScreen = true
                model.showLights(rest == "on")
            case "lights":
                // Tells every change of the window's three lights for so many milliseconds: lights:1000
                await watchLights(model, in: window, for: Int(rest) ?? 0)
            case "selfie":
                // Takes a picture of the app's windows as they are now: selfie:<folder>
                Shots.selfie(into: rest)
            case "film":
                // Films the window while the steps after it are taken: film:<folder>|<seconds>|<pictures a second>,
                // and |<x>,<y>,<width>,<height> for only a part of it, counted from its upper left, or |island for the Island.
                let fields = rest.split(separator: "|").map(String.init)
                let filmed = fields.last == "island" ? NSApp.windows.first { $0 is IslandPanel } : window
                if fields.count >= 3, let seconds = Double(fields[1]), let rate = Double(fields[2]), let window = filmed, let number = UInt32(exactly: window.windowNumber) {
                    var part = CGRect.null
                    let sides = fields.count > 3 ? fields[3].split(separator: ",").compactMap { Double($0) } : []
                    if sides.count == 4, let screen = NSScreen.screens.first {
                        // The window server counts from the upper left of the first screen.
                        part = CGRect(x: window.frame.minX + sides[0], y: screen.frame.height - window.frame.maxY + sides[1], width: sides[2], height: sides[3])
                    }
                    Shots.film(window: number, into: fields[0], seconds: seconds, every: 1 / max(1, rate), part: part, onGray: fields.last == "island")
                }
            case "play", "plays":
                // Plays the open work's last turn again, as an agent at work: play:2 at half the pace, play:1|all from
                // the user's first words, play:1|last|9 as one turn nine times as long. The next step waits, but not for plays.
                let fields = rest.split(separator: "|").map(String.init)
                if let current {
                    let times = fields.count > 2 ? Int(fields[2]) ?? 1 : 1
                    let turn = Task { await play(current, pace: fields.first.flatMap(Double.init) ?? 1, all: fields.count > 1 && fields[1] == "all", times: times, model: model) }
                    if parts.first == "play" { await turn.value }
                }
            case "meter":
                // Measures how smooth the steps after it are: meter:<name>, and meter alone to tell.
                if rest.isEmpty { Meter.shared.end() } else { Meter.shared.begin(rest) }
            case "layers":
                // Tells how what the longest list shows is nested: layers:<how many of each>
                var lists: [NSScrollView] = []
                func find(_ view: NSView) {
                    guard !view.isHidden else { return }
                    if let list = view as? NSScrollView { lists.append(list) }
                    view.subviews.forEach(find)
                }
                for window in NSApp.windows { if let view = window.contentView { find(view) } }
                if let document = lists.compactMap(\.documentView).max(by: { $0.frame.height < $1.frame.height }), let layer = document.layer {
                    Painter.tree(of: layer, most: Int(rest) ?? 60)
                }
            case "rests":
                // `rests:on` lets the sky come to rest, as when nobody has touched the Mac for a while, and `rests:off` wakes it.
                SkyRest.isAlone = rest == "on"
            case "saves":
                // `saves:on` has the app take it that the Mac saves power, and `saves:off` that it has enough.
                SkyRest.savesPower = rest == "on"
            case "moves":
                // Tells what goes on moving without end in each window: such things take power for as long as they are seen.
                // `moves:all` goes through every page, and tells of each what moves there in sight.
                if rest == "all" {
                    await lookOverMoves(model)
                    break
                }
                for window in NSApp.windows where window.isVisible {
                    if let layer = window.contentView?.layer { Painter.moving(in: layer, named: window is IslandPanel ? "the Island" : window.title) }
                }
            case "costs":
                for window in NSApp.windows where window.isVisible {
                    if let layer = window.contentView?.layer { Painter.costs(in: layer, named: window is IslandPanel ? "the Island" : window.title, most: Int(rest) ?? 24) }
                }
            case "paints":
                // Tells which layers are painted again by the steps after it: paints:on, and paints alone to tell.
                if rest.isEmpty { Painter.shared.end() } else { Painter.shared.begin() }
            case "blanks":
                // Tells whether anything of a text in sight wasn't there after a turn: blanks:on, and blanks alone to tell.
                if rest.isEmpty { Blanks.shared.end() } else if let window { Blanks.shared.begin(in: window) }
            case "many":
                // Puts a dozen more pieces of work in the list, as weeks of it do.
                if let demo = try? DemoWorld.load() { Scenes.fill(model, words: demo.scenario) }
                try? await Task.sleep(for: .milliseconds(600))
            case "aside":
                // A long answer on the side. The made-up day has only a short one.
                await Scenes.answerLong(rest, on: model)
            case "summed":
                // What came before was summed up: its line comes into the talk with the Personal Agent.
                if let demo = try? DemoWorld.load() { model.world.personal.thread.insert(Scenes.summed(demo.scenario), at: 2) }
            case "above":
                // A page from further back brings where the talk was begun afresh. It comes above what is shown, and nothing goes.
                if let demo = try? DemoWorld.load() {
                    let first = model.world.personal.thread.first?.time ?? model.world.now
                    let mark = Said(id: "afresh_above", .afresh, time: first.addingTimeInterval(-7200))
                    let asked = Said(id: "u_above", .user(demo.scenario["chat.question"]), time: first.addingTimeInterval(-7100))
                    model.world.personal.thread = [mark, asked] + model.world.personal.thread
                }
                try? await Task.sleep(for: .milliseconds(1800))
                tellHidden(in: window, of: model)
            case "hidden":
                // Tells how many parts of the longest list in the window can't be seen though they are there.
                tellHidden(in: window, of: model)
            case "anew":
                // Makes the agent one that was never talked to.
                if let demo = try? DemoWorld.load() { Scenes.beginsAnew(&model.world.personal, demo) }
                try? await Task.sleep(for: .milliseconds(300))
            case "makes":
                // Two turns that made something, in the piece of work that is open.
                if let demo = try? DemoWorld.load(), let work = model.currentWork { model.world.update(work.id) { Scenes.makes(&$0, demo) } }
                try? await Task.sleep(for: .milliseconds(600))
            case "cut":
                // Tells how many texts in the window are higher than their place: those would be seen without their end.
                let texts = window?.contentView.map { views(of: WordsView.self, in: $0) } ?? []
                let cut = texts.filter { text in
                    guard let manager = text.layoutManager, let container = text.textContainer else { return false }
                    return manager.usedRect(for: container).maxY > text.frame.height + 1
                }
                print("cut: \(cut.count) of \(texts.count) texts\(cut.first.map { " · “\($0.string.prefix(30))” is set for \(Int($0.textContainer?.size.width ?? 0)) and stands in \(Int($0.frame.width))" } ?? "")")
            case "taken":
                // Tells what is taken along of each text in the window when all of it is selected, by a pasteboard of its own.
                for text in window?.contentView.map({ views(of: WordsView.self, in: $0) }) ?? [] where text.isSelectable {
                    let board = NSPasteboard.withUniqueName()
                    text.selectAll(nil)
                    if text.writeSelection(to: board, type: .string) { print("taken: \((board.string(forType: .string) ?? "").debugDescription)") }
                    text.setSelectedRange(NSRange(location: 0, length: 0))
                    board.releaseGlobally()
                }
            case "marks":
                // Has the agent of the open work say all that Markdown can do.
                if let current { model.world.update(current.id) { $0.items.append(WorkItem(id: "marks", .answer(Scenes.markdown))) } }
                try? await Task.sleep(for: .milliseconds(600))
            case "says":
                // The Personal Agent said so many paragraphs while the user was elsewhere, or a table: says:8, says:table
                model.putOff.formUnion(model.world.waiting.compactMap { $0.state.need?.id })
                let line = model.world.personal.thread.lazy.compactMap { if case .agent(let text, _, _) = $0.kind { text } else { nil } }.first ?? ""
                let table = "\n\n| 1 | 2 |\n|---|---|\n" + Array(repeating: "| \(line) | \(line) |", count: 6).joined(separator: "\n")
                model.word = Word(id: "says", text: rest == "table" ? line + table : Array(repeating: line, count: Int(rest) ?? 1).joined(separator: "\n\n"), time: model.clock.time(Date()))
            case "essay":
                // Has the agents say something far longer than the window, a few times: essay:<paragraphs>|<times>
                let fields = rest.split(separator: "|").compactMap { Int($0) }
                writeEssays(of: fields.first ?? 40, times: fields.count > 1 ? fields[1] : 2, model: model)
                try? await Task.sleep(for: .seconds(1))
                print("essay: \(model.currentWork?.items.count ?? 0) items · \(model.world.personal.thread.count) said")
            case "hears":
                // The Personal Agent writes on while the steps after it are taken: hears:<pieces a second>|<seconds>
                let fields = rest.split(separator: "|").compactMap { Double($0) }
                let (rate, seconds) = (fields.first ?? 20, fields.count > 1 ? fields[1] : 10)
                Task { await writeOn(rate: rate, seconds: seconds, model: model) }
            case "long":
                // Makes the open work and the talk as long as those of a day are: long:<times>
                makeLong(Int(rest) ?? 10, model: model)
                try? await Task.sleep(for: .seconds(1.5))
                print("long: \(model.currentWork?.items.count ?? 0) items · \(model.world.personal.thread.count) said")
            case "glide":
                // Scrolls as two fingers do, sixty times a second: glide:<points each time>|<seconds>[|<x>,<y>]
                let parts = rest.split(separator: "|")
                let (fields, spot) = (parts.prefix(2).compactMap { Double($0) }, parts.dropFirst(2).first?.split(separator: ",").compactMap { Double($0) } ?? [])
                for _ in 0..<Int((fields.count > 1 ? fields[1] : 1) * 60) {
                    scroll(by: fields.first ?? 10, at: spot.count == 2 ? CGPoint(x: spot[0], y: spot[1]) : nil)
                    try? await Task.sleep(for: .milliseconds(16))
                }
            case "swipe":
                // Scrolls as two fingers on a trackpad do: swipe:<points each time>|<times>
                let fields = rest.split(separator: "|").compactMap { Double($0) }
                let times = fields.count > 1 ? Int(fields[1]) : 20
                let stood = await swipe(by: fields.first ?? 20, times: times)
                print("swipe: at the beginning of the list \(stood) of \(times) times")
            case "letters":
                // Types words where the keys go, letter by letter, as a quick hand does: letters:<words>
                var lost = ""
                for letter in rest {
                    // Each goes to whoever has the keys at that moment.
                    if let editor = window?.firstResponder as? NSTextView {
                        editor.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
                    } else if let digits = window?.firstResponder as? DigitTaker {
                        if !digits.press(String(letter), false) { lost.append(letter) }
                    } else {
                        lost.append(letter)
                    }
                    try? await Task.sleep(for: .milliseconds(40))
                }
                let box = model.tab == .fen ? AppModel.fenBox : model.currentWork?.id ?? ""
                print("letters: lost “\(lost)” · box “\(box == AppModel.fenBox ? model.fenDraft : model.drafts[box] ?? "")” · on the side \(model.asides[box].map { "“\($0.draft)”, asked \($0.asks.count)" } ?? "nothing")")
            case "looks":
                // What a look at the server does when nothing changed: the time goes on. looks:<times>
                for _ in 0..<(Int(rest) ?? 10) {
                    model.world.now = Date()
                    try? await Task.sleep(for: .milliseconds(100))
                }
            case "busy":
                // Keeps the app itself busy for a while, as a long piece of drawing does: busy:<seconds>
                let until = Date().addingTimeInterval(Double(rest) ?? 0.3)
                while Date() < until { usleep(2000) }
            default:
                print("unknown step: \(step)")
            }
        }
        for step in steps { await take(step) }
        if !shown { show(model) }
    }

    private static func lookOverMoves(_ model: AppModel) async {
        guard let layer = window?.contentView?.layer else { return }
        var pages: [(name: String, go: () -> Void)] = []
        for view in FenView.allCases where view != .mind { pages.append(("\(view)", { (model.tab, model.fenView) = (.fen, view) })) }
        for tab in MindTab.allCases { pages.append(("mind \(tab)", { (model.tab, model.fenView, model.mindTab) = (.fen, .mind, tab) })) }
        for part in WorkTab.allCases { pages.append(("work \(part)", { (model.tab, model.workView, model.workTab) = (.work, .one, part) })) }
        pages.append(("side by side", { model.tab = .work; model.board.turn(to: .beside) }))
        pages.append(("files", { model.tab = .files }))
        for tab in SettingsTab.allCases { pages.append(("settings \(tab)", { (model.settingsTab, model.overlay) = (tab, .machine) })) }
        for overlay in [Overlay.search, .sky, .newWork, .session, .usage, .workUsage, .welcome] { pages.append(("\(overlay)", { model.overlay = overlay })) }
        for page in pages {
            page.go()
            try? await Task.sleep(for: .milliseconds(1400))
            Painter.moving(in: layer, named: page.name, tellsAll: false)
        }
        model.overlay = nil
    }

    private static func lookOverBar(_ model: AppModel) async {
        guard let window, let content = window.contentView, let frame = content.superview else { return }
        var pages: [(name: String, go: () -> Void)] = FenView.allCases.map { view in ("\(view)", { (model.tab, model.fenView) = (.fen, view) }) }
        pages.append(("files", { model.tab = .files }))
        pages.append(("side by side", { model.tab = .work; model.board.turn(to: .beside) }))
        for part in WorkTab.allCases { pages.append(("\(part)", { (model.tab, model.workView, model.workTab) = (.work, .one, part) })) }
        var covered: [String] = []
        for page in pages {
            page.go()
            try? await Task.sleep(for: .milliseconds(700))
            let taken = stride(from: 100, to: content.bounds.width - 20, by: 15).compactMap { x -> String? in
                let point = frame.convert(CGPoint(x: x, y: window.frame.height - 27), from: nil)
                guard let view = content.hitTest(point), view is NSScrollView || view.enclosingScrollView != nil else { return nil }
                return String(describing: type(of: view))
            }
            if let first = taken.first { covered.append("\(page.name) by \(first)") }
        }
        print("bar: \(pages.count) pages, " + (covered.isEmpty ? "and each click on it arrives" : "and it is covered on \(covered.joined(separator: ", "))"))
    }

    /// The first view of a kind under another one.
    private static func find<V: NSView>(_ kind: V.Type, under view: NSView?) -> V? {
        guard let view, !view.isHidden else { return nil }
        if let found = view as? V { return found }
        for child in view.subviews {
            if let found = find(kind, under: child) { return found }
        }
        return nil
    }

    /// The box's field as a hand finds it: with the keys, a file dropped into it, and one pasted.
    private static func useField(_ rest: String, model: AppModel) async {
        let fields = rest.split(separator: "|", maxSplits: 1).map(String.init)
        // What is written in, among all that shows text: a line of a talk that can be selected is a field too.
        var texts: [NSView] = []
        func gather(_ view: NSView) {
            guard !view.isHidden else { return }
            if view is NSTextField || view is NSTextView { texts.append(view) }
            view.subviews.forEach(gather)
        }
        if let content = window?.contentView { gather(content) }
        guard let window, let field = texts.last(where: { $0 is LinesView || ($0 as? NSTextField)?.isEditable == true }) else {
            return print("field: none to write in among \(Set(texts.map { "\(type(of: $0))" }).sorted())")
        }
        let box = model.tab == .fen ? AppModel.fenBox : model.currentWork?.id ?? ""
        // Files by their paths, or words after `text:`.
        let what = fields.count > 1 ? fields[1] : ""
        let words = what.hasPrefix("text:") ? String(what.dropFirst(5)) : nil
        let files = words == nil ? what.split(separator: ",").map { URL(fileURLWithPath: String($0)) as NSURL } : []
        model.pasteboard = ownPasteboard
        ownPasteboard.clearContents()
        if !files.isEmpty { ownPasteboard.writeObjects(files) }
        if let words { ownPasteboard.setString(words, forType: .string) }
        var written: String { String(((field as? NSTextField)?.stringValue ?? (field as? NSTextView)?.string ?? "").prefix(40)) }
        switch fields.first ?? "" {
        case "focus":
            let took = window.makeFirstResponder(field)
            try? await Task.sleep(for: .milliseconds(300))
            let editor = window.firstResponder
            FieldDrops.teachTheOneInUse()
            print("field: \(type(of: field)) · took the keys \(took) · typed in \(editor.map { "\(type(of: $0))" } ?? "nothing") · box \(model.typingIn ?? "none") · the field takes drags of \(field.registeredDraggedTypes.count) kinds, its editor of \((editor as? NSView)?.registeredDraggedTypes.count ?? 0)")
        case "drop":
            guard let editor = window.firstResponder as? NSTextView else { return print("field drop: the keys aren’t in an editor") }
            let drag = Drag(board: ownPasteboard, window: window)
            let entered = editor.draggingEntered(drag)
            let highlighted = model.dropping
            let took = editor.performDragOperation(drag)
            try? await Task.sleep(for: .milliseconds(900))
            print("field drop: wants \(entered == .copy ? "a copy" : "\(entered.rawValue)") · lit \(highlighted ?? "nothing") · took \(took) · text “\(written)” · box \(model.attachments(in: box).map(\.name))")
        case "paste":
            guard let editor = window.firstResponder as? NSTextView else { return print("field paste: the keys aren’t in an editor") }
            // Words are the field's own to paste, and it takes them from the Mac's clipboard: that is never tried here.
            guard !files.isEmpty else { return print("field paste: only files are tried") }
            editor.paste(nil)
            try? await Task.sleep(for: .milliseconds(900))
            print("field paste: text “\(written)” · box \(model.attachments(in: box).map(\.name))")
        case "cmdv":
            // On the way that the real keys take: through the menu bar, to whoever has them.
            await useEditKeys(["v"], in: window)
            try? await Task.sleep(for: .milliseconds(1000))
            print("field ⌘V: text “\(written)” · box \(model.attachments(in: box).map(\.name))")
        default:
            print("field: \(fields.first ?? "")?")
        }
    }

    /// A drag that brings what a clipboard of the probe's own holds, as far as a field asks about it.
    final class Drag: NSObject, NSDraggingInfo {
        let board: NSPasteboard
        let window: NSWindow
        init(board: NSPasteboard, window: NSWindow) {
            self.board = board
            self.window = window
        }

        var draggingDestinationWindow: NSWindow? { window }
        var draggingSourceOperationMask: NSDragOperation { .copy }
        lazy var draggingLocation = NSPoint(x: window.frame.width / 2, y: 40)
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { board }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }

    /// A clipboard of the probe's own, so that nothing of the user's is read or written.
    static let ownPasteboard = NSPasteboard.withUniqueName()

    /// What goes with a message, the way the box does it: `attach:fen|/a|/b`, `paste:work|picture:/a`,
    /// `send:fen|words`, `detach:fen|0`. The box is `fen`, or `work` for the piece of work that is open.
    private static func give(_ step: String, _ rest: String, model: AppModel) async {
        let fields = rest.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let work = fields.first == "work" ? model.currentWork?.id : nil
        guard let first = fields.first, first == "fen" || work != nil else { return print("\(step): no such box") }
        let box = work ?? AppModel.fenBox
        switch step {
        case "attach":
            model.attach(fields.dropFirst().map { URL(fileURLWithPath: $0) }, to: box)
        case "paste":
            // Never the Mac's own clipboard: what is pasted here is put on one that only this run has.
            model.pasteboard = ownPasteboard
            ownPasteboard.clearContents()
            let what = fields.dropFirst().joined(separator: "|").split(separator: ":", maxSplits: 1).map(String.init)
            guard what.count == 2 else { return print("paste: what?") }
            switch what[0] {
            case "file": ownPasteboard.writeObjects(what[1].split(separator: ",").map { URL(fileURLWithPath: String($0)) as NSURL })
            case "picture": ownPasteboard.setData(try? Data(contentsOf: URL(fileURLWithPath: what[1])), forType: .png)
            default: ownPasteboard.setString(what[1], forType: .string)
            }
            print("paste \(what[0]): \(model.paste(into: box) ? "taken for the message" : "left to the field")")
        case "detach":
            let files = model.attachments(in: box)
            if let index = fields.dropFirst().first.flatMap({ Int($0) }), files.indices.contains(index) { model.detach(files[index].id, from: box) }
        default:
            // As the box does: not while something is still on its way.
            for _ in 0..<100 where model.isGiving(in: box) { try? await Task.sleep(for: .milliseconds(100)) }
            model.send(fields.dropFirst().joined(separator: "|"), to: work)
            try? await Task.sleep(for: .milliseconds(300))
        }
        let files = model.attachments(in: box)
        print("box \(first): " + (files.isEmpty ? "nothing" : files.map { "\($0.name) [\($0.state)\($0.isPicture ? ", picture" : "")]" }.joined(separator: ", ")))
    }

    /// Steps on the live screen: state, click, right, move, drag, scroll, keys, key, cmd, ime, copy, pasted.
    private static func useScreen(_ step: String, window: NSWindow?, model: AppModel) async {
        let fields = step.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let what = fields.first ?? ""
        let with = fields.count > 1 ? fields[1] : ""
        guard let window, let pane = find(ScreenPane.self, under: window.contentView) else {
            print("screen \(what): there is no live screen · computer \(model.world.computer.map { "\($0.power)" } ?? "none")")
            return
        }
        if pane.pasteboard !== ownPasteboard { pane.pasteboard = ownPasteboard }
        let now = ProcessInfo.processInfo.systemUptime
        /// A place on the screen as the window counts it.
        func place(_ text: String) -> NSPoint {
            let parts = text.split(separator: ",").compactMap { Double($0) }
            let (x, y) = (parts.first ?? 0.5, parts.count > 1 ? parts[1] : 0.5)
            return pane.convert(NSPoint(x: pane.bounds.width * x, y: pane.bounds.height * y), to: nil)
        }
        func mouse(_ kind: NSEvent.EventType, _ at: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        func key(_ kind: NSEvent.EventType, _ code: UInt16, _ written: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
            NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: flags, timestamp: now, windowNumber: window.windowNumber, context: nil, characters: written, charactersIgnoringModifiers: written, isARepeat: false, keyCode: code)
        }
        switch what {
        case "state":
            let session = pane.session
            print("screen state: live \(session?.isLive ?? false) · \(Int(session?.size.width ?? 0))x\(Int(session?.size.height ?? 0)) · your turn \(pane.isUserTurn) · keys go to \(window.firstResponder === pane ? "the screen" : "something else") · pointer \(session?.cursor.map { "\($0.width)x\($0.height)" } ?? "none") · view \(Int(pane.bounds.width))x\(Int(pane.bounds.height))")
        case "click", "right":
            let at = place(with)
            let (down, up): (NSEvent.EventType, NSEvent.EventType) = what == "right" ? (.rightMouseDown, .rightMouseUp) : (.leftMouseDown, .leftMouseUp)
            if let event = mouse(down, at) { what == "right" ? pane.rightMouseDown(with: event) : pane.mouseDown(with: event) }
            if let event = mouse(up, at) { what == "right" ? pane.rightMouseUp(with: event) : pane.mouseUp(with: event) }
        case "move":
            if let event = mouse(.mouseMoved, place(with)) { pane.mouseMoved(with: event) }
        case "drag":
            let (from, to) = (place(with), place(fields.count > 2 ? fields[2] : with))
            if let event = mouse(.leftMouseDown, from) { pane.mouseDown(with: event) }
            for part in 1...4 {
                let at = NSPoint(x: from.x + (to.x - from.x) * Double(part) / 4, y: from.y + (to.y - from.y) * Double(part) / 4)
                if let event = mouse(.leftMouseDragged, at) { pane.mouseDragged(with: event) }
            }
            if let event = mouse(.leftMouseUp, to) { pane.mouseUp(with: event) }
        case "scroll":
            // As a wheel turns: so many lines, up when the number is above nothing.
            if let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(with) ?? 1, wheel2: 0, wheel3: 0), let event = NSEvent(cgEvent: wheel) {
                pane.scrollWheel(with: event)
            }
        case "tap":
            // As a hand does it: the window gets the click and finds whom it is for.
            let at = place(with)
            if let event = mouse(.leftMouseDown, at) { window.sendEvent(event) }
            if let event = mouse(.leftMouseUp, at) { window.sendEvent(event) }
        case "typed":
            // As a keyboard does it: the app gets each key and finds whom it is for.
            for letter in with {
                if let event = key(.keyDown, 0, String(letter)) { NSApp.sendEvent(event) }
                if let event = key(.keyUp, 0, String(letter)) { NSApp.sendEvent(event) }
            }
        case "hit":
            // Whom a click at this place is for, as the window finds it.
            let found = window.contentView?.superview?.hitTest(place(with)) ?? window.contentView?.hitTest(place(with))
            print("screen hit \(with): \(found.map { String(describing: type(of: $0)) } ?? "nobody")\(found === pane ? ", the screen" : "")")
        case "shortcut":
            // As the app does it for the window that is typed in: the window asks its views, from the top.
            if let event = key(.flagsChanged, 55, "", NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x08)) { NSApp.sendEvent(event) }
            if let event = key(.keyDown, 9, with, .command) { print("screen shortcut \(with): taken in the window \(window.performKeyEquivalent(with: event))") }
            if let event = key(.flagsChanged, 55, "", []) { NSApp.sendEvent(event) }
        case "keys":
            for letter in with {
                if let event = key(.keyDown, 0, String(letter)) { pane.keyDown(with: event) }
                if let event = key(.keyUp, 0, String(letter)) { pane.keyUp(with: event) }
            }
        case "key":
            let codes: [String: (UInt16, String)] = ["return": (36, "\r"), "esc": (53, "\u{1B}"), "tab": (48, "\t"), "left": (123, "\u{F702}"), "delete": (51, "\u{7F}"), "f6": (97, "\u{F709}"), "f7": (98, "\u{F70A}"), "f8": (100, "\u{F70B}"), "f5": (96, "\u{F708}"), "f3": (99, "\u{F706}")]
            if let (code, written) = codes[with] {
                if let event = key(.keyDown, code, written) { pane.keyDown(with: event) }
                if let event = key(.keyUp, code, written) { pane.keyUp(with: event) }
            }
        case "cmd":
            // Command with a letter, as a shortcut comes: the key held with it goes down, the shortcut, and up again.
            if let event = key(.flagsChanged, 55, "", NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x08)) { pane.flagsChanged(with: event) }
            if let event = key(.keyDown, 9, with, .command) { print("screen cmd \(with): taken by the screen \(pane.performKeyEquivalent(with: event))") }
            if let event = key(.flagsChanged, 55, "", []) { pane.flagsChanged(with: event) }
        case "ime":
            pane.setMarkedText(with, selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            try? await Task.sleep(for: .milliseconds(600))
            pane.insertText(with, replacementRange: NSRange(location: NSNotFound, length: 0))
        case "copy":
            ownPasteboard.clearContents()
            ownPasteboard.setString(with, forType: .string)
        case "pasted":
            print("screen pasted: “\(ownPasteboard.string(forType: .string) ?? "")”")
        default:
            print("screen: no such step, \(what)")
        }
    }

    /// What a piece of work did since the user last spoke is taken away, and comes again one thing after the
    /// other: a step begins and ends, and what it says is written word by word.
    private static func play(_ work: Work, pace: Double, all: Bool, times: Int, model: AppModel) async {
        let mine = { (item: WorkItem) in WorkLine.side(of: item) == .you }
        guard let from = all ? work.items.firstIndex(where: mine) : work.items.lastIndex(where: mine) else { return }
        let nap = { (seconds: Double) in try? await Task.sleep(for: .seconds(seconds * pace)) }
        // The made-up morning goes round by itself: it stops, so that it doesn't put back what is played.
        (model.source as? DemoSource)?.stop()
        model.world.update(work.id) {
            $0.items.removeSubrange((from + 1)...)
            $0.state = .working(doing: "Thinking", progress: nil)
        }
        await nap(1.1)
        // What is played again after the first time gets names of its own.
        let rounds = (0..<max(1, times)).flatMap { round in
            work.items[(from + (round == 0 || !all ? 1 : 0))...].map { WorkItem(id: round == 0 ? $0.id : "\($0.id)~\(round)", $0.kind) }
        }
        for item in rounds {
            switch item.kind {
            case .step(var step):
                let wasNow = step.isNow
                step.isNow = true
                model.world.update(work.id) { $0.items.append(WorkItem(id: item.id, .step(step))) }
                await nap(0.8)
                step.isNow = wasNow
                model.world.update(work.id) { work in
                    if let index = work.items.firstIndex(where: { $0.id == item.id }) { work.items[index].kind = .step(step) }
                }
                await nap(wasNow ? 0.6 : 0.12)
            case .answer(let text):
                await nap(0.7)
                var words = ""
                for word in text.split(separator: " ") {
                    words += (words.isEmpty ? "" : " ") + word
                    let said = words
                    model.world.update(work.id) { work in
                        if let index = work.items.firstIndex(where: { $0.id == item.id }) {
                            work.items[index].kind = .answer(said)
                        } else {
                            work.items.append(WorkItem(id: item.id, .answer(said)))
                        }
                    }
                    await nap(0.07)
                }
                await nap(0.5)
            default:
                await nap(0.9)
                model.world.update(work.id) { $0.items.append(item) }
                await nap(0.3)
            }
        }
        model.world.update(work.id) { $0.state = work.state }
    }

    /// The open work and the talk, many times over, each time with a long answer that has all its parts.
    private static func makeLong(_ times: Int, model: AppModel) {
        (model.source as? DemoSource)?.stop()
        if let work = model.currentWork {
            model.world.update(work.id) { long in
                long.items = (0..<times).flatMap { round in
                    work.items.map { WorkItem(id: "\($0.id)~\(round)", $0.kind) } + [WorkItem(id: "long~\(round)", .answer(Scenes.markdown))]
                }
            }
        }
        let thread = model.world.personal.thread
        model.world.personal.thread = (0..<times).flatMap { round in
            thread.map { Said(id: "\($0.id)~\(round)", $0.kind, time: $0.time) }
                + [Said(id: "long~\(round)", .agent(Scenes.hardAnswer, points: [], wokeBy: ""), time: model.world.now)]
        }
    }

    /// Very long answers, each with words and code, and a short one after it.
    private static func writeEssays(of paragraphs: Int, times: Int, model: AppModel) {
        for time in 0..<times {
            let parts = (0..<paragraphs).map { "\($0 + 1). \(Scenes.hardAnswer)" + ($0 % 6 == 2 ? "\n\n```\nnorth = 40\nsouth = 52\npier = north + 12\n```" : "") }
            let long = parts.joined(separator: "\n\n")
            for (id, text) in [("essay~\(time)", long), ("short~\(time)", "That is all of it.")] {
                model.world.personal.thread.append(Said(id: id, .agent(text, points: [], wokeBy: ""), time: model.world.now))
                if let work = model.currentWork { model.world.update(work.id) { $0.items.append(WorkItem(id: id, .answer(text))) } }
            }
        }
    }

    /// An answer that comes piece by piece, as one does from a server.
    private static func writeOn(rate: Double, seconds: Double, model: AppModel) async {
        let words = Scenes.markdown.split(separator: " ", omittingEmptySubsequences: false)
        model.world.personal.mood = .talking
        for count in 0..<Int(rate * seconds) {
            model.world.hear(words[count % words.count] + " ", in: "writes")
            try? await Task.sleep(for: .seconds(1 / rate))
        }
        model.world.personal.mood = .resting
    }

    /// The views of a kind that are in sight. A page that is kept behind another one isn't.
    static func views<Kind: NSView>(of kind: Kind.Type, in view: NSView) -> [Kind] {
        guard !view.isHidden else { return [] }
        return ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { views(of: kind, in: $0) }
    }

    /// Prints how many parts of the longest list in a window are hidden. None of a talk that is shown should be.
    private static func tellHidden(in window: NSWindow?, of model: AppModel) {
        guard var list = scrollViews(in: window?.contentView).compactMap(\.documentView).max(by: { $0.frame.height < $1.frame.height })?.layer else { return }
        while let one = list.sublayers?.first, list.sublayers?.count == 1, one.bounds.size == list.bounds.size { list = one }
        let parts = list.sublayers ?? []
        print("hidden: \(parts.count { $0.isHidden }) of \(parts.count) parts of the list · \(model.world.personal.thread.count) said")
    }

    private static func scrollViews(in view: NSView?) -> [NSScrollView] {
        guard let view, !view.isHidden else { return [] }
        return (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap { scrollViews(in: $0) }
    }

    static var window: NSWindow? {
        NSApp.windows.first { $0.title == "Starfen" && $0.isVisible }
    }

    /// Turns the wheel of a mouse over the window, as a hand would: up for more than zero.
    private static func scroll(by points: Double, at place: CGPoint?) {
        guard let window, let content = window.contentView,
              let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(points), wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: made) else { return }
        let place = place ?? CGPoint(x: 420, y: window.frame.height / 2)
        guard let under = content.hitTest(content.superview?.convert(place, from: nil) ?? place) else { return }
        under.scrollWheel(with: event)
    }

    /// Two fingers that move on a trackpad, as the system tells a list of them. Returns how often they had no way to go back.
    private static func swipe(by points: Double, times: Int) async -> Int {
        guard let window, let list = window.contentView?.hitTest(CGPoint(x: 420, y: window.frame.height / 2))?.enclosingScrollView else { return 0 }
        var stood = 0
        // It begins with 1, goes on with 2, and ends with 4.
        for index in 0...times {
            if list.contentView.bounds.minY < 1 - list.contentInsets.top { stood += 1 }
            guard let made = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(index < times ? points : 0), wheel2: 0, wheel3: 0) else { return stood }
            made.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            made.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : index < times ? 2 : 4)
            if let event = NSEvent(cgEvent: made) { list.scrollWheel(with: event) }
            try? await Task.sleep(for: .milliseconds(16))
        }
        return stood
    }

    private static func told(_ usage: Usage, _ clock: Clock) -> String {
        let limits = usage.limits.map { "\($0.name) \($0.leftWords) left\($0.resets(clock).map { " (\($0))" } ?? "")" }
        let habits = "day \(usage.day.map { "\(Int($0.share))% \($0.advice)" }) week \(usage.week.map { "\(Int($0.share))% \($0.advice)" })"
        return "\(usage.planName.isEmpty ? "no plan" : usage.planName) · \(limits) · \(habits) · cost \(usage.cost) · \(usage.askedAt == nil ? "came along" : "asked")"
    }

    private static func given(_ files: [Attachment]) -> String {
        files.isEmpty ? "" : " · with " + files.map { "\($0.name)\($0.isPicture ? " (picture)" : "") \($0.file == nil ? "not kept" : "kept")" }.joined(separator: ", ")
    }

    static func show(_ model: AppModel) {
        let world = model.world
        let start = model.isStarting ? " · starting" : model.canStart ? " · can start" : ""
        print("== \(world.machine.name) · home \(world.machine.home) · at once \(world.machine.atOnce) · problem \(model.problem ?? "none")\(start)\(model.startProblem.map { " · \($0)" } ?? "")")
        print("agents: " + world.agents.map { "\($0.id)\($0.isOn ? "" : " (off)") [\($0.permissions.rawValue)]" }.joined(separator: ", "))
        for agent in world.agents where !agent.usage.isEmpty { print("  usage \(agent.id): \(told(agent.usage, model.clock))") }
        print("devices: " + world.devices.map { "\($0.name) (\($0.may))" }.joined(separator: ", "))
        print("personal: \(world.personal.name) awake \(world.personal.isAwake) next \(world.personal.next.map(model.clock.time) ?? "-") \(world.personal.nextTitle) · plans \(world.personal.plans.map(\.title)) · scopes \(world.personal.scopes.map { "\($0.id)=\($0.trust)" })")
        for said in world.personal.thread { print("  thread \(said.id.prefix(18)): \(said.kind)\(given(said.files))") }
        print("files \(model.desk.spot.path): " + world.files.entries.map(\.name).joined(separator: ", "))
        if let word = model.word { print("word: \(word.text)") }
        for session in world.sessions { print("session \(session.id.prefix(8)) “\(session.title)” \(session.agent) \(session.folder) \(model.clock.ago(session.at))") }
        print("island: \(model.island.name) · finished \(model.finished)")
        for work in world.works {
            print("-- \(work.id.prefix(14)) “\(work.title)” \(work.agent) \(work.folder) [\(work.permissions.rawValue)] \(work.state)")
            for item in work.items { print("   \(item.id.prefix(22)): \(item.kind)\(given(item.files))") }
            if !work.checkpoints.isEmpty { print("   checkpoints: \(work.checkpoints.map(\.title))") }
            if !work.changes.isEmpty { print("   changes: \(work.changes.map { "\($0.path) +\($0.added) -\($0.removed)" })") }
            if !work.background.isEmpty { print("   background: \(work.background.map { "\($0.title) \($0.status.rawValue)" })") }
        }
    }
}
#endif
