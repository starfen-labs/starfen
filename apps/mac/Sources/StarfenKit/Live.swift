import Foundation

/// Makes what a client shows out of what a server answers.
public enum Live {
    // MARK: Paths and names

    /// A path as the user reads it: under the home folder it begins with `~`.
    public static func short(_ path: String, home: String) -> String {
        guard !home.isEmpty, home != "/" else { return path }
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// The sessions an agent keeps in a folder, without those that a work here already goes on with.
    public static func sessions(_ model: JSON, agent: String, path: String, home: String, taken: Set<String>) -> [PastSession] {
        model["sessions"].array.compactMap { json in
            guard let id = json["id"].string, !taken.contains(id), let at = json["updated_at"].date else { return nil }
            let title = json["title"].text.firstLine.trimmingCharacters(in: .whitespaces)
            return PastSession(id: id, agent: agent, title: title.isEmpty ? "A session without a name" : title.clipped(70), folder: short(path, home: home), path: path, at: at)
        }
    }

    /// When something happened last in each session that an agent keeps in a folder, by the session's ID.
    public static func touched(_ model: JSON) -> [String: Date] {
        let known = model["sessions"].array.compactMap { json in json["id"].string.flatMap { id in json["updated_at"].date.map { (id, $0) } } }
        return Dictionary(known, uniquingKeysWith: max)
    }

    /// The same path where it really is.
    public static func full(_ path: String, home: String) -> String {
        if path == "~" { return home }
        return path.hasPrefix("~/") ? home + path.dropFirst(1) : path
    }

    /// A path as a step tells it: inside the folder that the work is in, only what comes after it.
    public static func told(_ path: String, in folder: String, home: String) -> String {
        if !folder.isEmpty, path.hasPrefix(folder + "/") { return String(path.dropFirst(folder.count + 1)) }
        return short(path, home: home)
    }

    /// The whole path of a file, which an agent may have named from its folder on. Nil if nobody knows that folder.
    public static func whole(_ path: String, in folder: String, home: String) -> String? {
        let path = full(path, home: home)
        if path.hasPrefix("/") { return path }
        let folder = full(folder, home: home)
        guard folder.hasPrefix("/"), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: folder).appendingPathComponent(path).standardizedFileURL.path
    }

    public static func permissions(_ id: String?) -> Permissions {
        id.flatMap(Permissions.init(rawValue:)) ?? .ask
    }

    public static func effort(_ id: String?) -> Effort? {
        id.flatMap { Effort(rawValue: $0.lowercased()) }
    }

    // MARK: Agents and this computer

    /// The Working Agents that are installed here, as the machine and the list of models tell them.
    public static func agents(machine: JSON, models: [JSON]) -> [WorkingAgent] {
        let commands = Dictionary(models.map { ($0["id"].text, $0["resume"].text) }, uniquingKeysWith: { first, _ in first })
        let lateOnes = Set(models.filter { $0["changes_at_once"].bool == false }.map { $0["id"].text })
        return machine["agents"].object.sorted { order($0.key) < order($1.key) }.compactMap { id, settings in
            guard settings["installed"].bool != false else { return nil }
            var agent = WorkingAgent(
                id: id, name: settings["name"].string ?? id,
                isOn: settings["on"].bool ?? true, canBeLed: settings["led"].bool ?? true,
                permissions: permissions(settings["permissions"].string), model: settings["model"].text,
                effort: effort(settings["effort"].string) ?? .medium, command: commands[id] ?? ""
            )
            let modes = settings["modes"].array.compactMap { Permissions(rawValue: $0["id"].text) }
            if !modes.isEmpty { agent.modes = Permissions.allCases.filter(modes.contains) }
            agent.changesAtOnce = !lateOnes.contains(id)
            return agent
        }
    }

    /// The three that Starfen began with come first, then the others by name.
    static func order(_ id: String) -> String {
        let known = ["claude-code", "codex", "opencode"]
        return known.firstIndex(of: id).map { "0\($0)" } ?? "1\(id)"
    }

    public static func machine(_ json: JSON, name: String, owner: String) -> Machine {
        let home = json["home"].text
        var machine = Machine(
            name: name, owner: owner, home: home,
            shared: json["shared"].string.map { short($0, home: home) },
            folders: json["folders"].array.compactMap(\.string).map { short($0, home: home) },
            atOnce: json["at_once"].int ?? 2, tidying: Tidying(json["workspaces"]), others: json["others"].array.count,
            timeZone: (json["time_zone"].string ?? json["host_time_zone"].string).flatMap(TimeZone.init(identifier:)) ?? .current
        )
        (machine.tailscale, machine.network) = reach(json)
        machine.version = json["version"].string
        return machine
    }

    /// How a computer is reached, as its server says it right now. A server that knows nothing of the network leaves that out.
    public static func reach(_ json: JSON) -> (tailscale: Tailscale, network: LocalNetwork?) {
        let away = json["tailscale"], near = json["network"]
        let name = away["address"].string.map(host)
        // An older server says only where it is, and it is on if it is anywhere.
        let tailscale = Tailscale(isOn: away["on"].bool ?? (name != nil), address: name, problem: away["problem"].string, fix: away["fix"].string.flatMap(Tailscale.Fix.init(rawValue:)))
        guard let isOn = near["on"].bool else { return (tailscale, nil) }
        let network = LocalNetwork(isOn: isOn, address: near["address"].string, here: near["here"].string, isPaused: near["paused"].bool == true, problem: near["problem"].string)
        return (tailscale, network)
    }

    /// An address without what comes before the name: `mias-mac.example.ts.net`.
    public static func host(_ address: String) -> String {
        var text = address
        for start in ["https://", "http://"] where text.hasPrefix(start) { text.removeFirst(start.count) }
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    /// The devices and scripts that have a key, with this computer first.
    public static func devices(keys: [JSON], machine: Machine, now: Date) -> [Device] {
        // Whoever asks with a key is one of the devices, and looks at the computer that runs Starfen from outside.
        let isOutside = keys.contains { $0["current"].bool == true }
        var here = Device(id: "here", name: machine.name, kind: .mac, note: isOutside ? "runs Starfen" : "this Mac", may: "Everything", isHere: true, isConnected: true)
        here.files = "everything"
        return [here] + keys.map { key in
            let used = key["last_used_at"].date
            let isAsking = key["current"].bool == true
            let isNear = isAsking || (used.map { now.timeIntervalSince($0) < 150 } ?? false)
            let kind: Device.Kind = switch key["platform"].text.lowercased() {
            case "ios", "android": .phone
            case "ipados": .tablet
            case "script": .script
            // A browser is of the platform “web”. What it runs on is in the name that it gave itself.
            default: key["name"].text.contains("iPad") ? .tablet : key["name"].text.contains("iPhone") || key["name"].text.contains("Android") ? .phone : .mac
            }
            let scopes = key["scopes"].array.compactMap(\.string)
            var device = Device(
                id: key["id"].text, name: key["name"].text, kind: kind,
                note: isAsking ? "this Mac" : isNear ? "connected now" : used.map { "last here \(Clock.span(max(60, now.timeIntervalSince($0)))) ago" } ?? "",
                may: may(scopes), isConnected: isNear
            )
            device.files = files(scopes)
            device.addedBy = key["added_by"].string
            // What it runs, as that is written. A browser and a script say nothing about it, and what isn't known stays as it was said.
            let written = ["ios": "iOS", "ipados": "iPadOS", "macos": "macOS", "android": "Android", "linux": "Linux", "windows": "Windows", "web": "", "script": ""]
            device.system = written[key["platform"].text.lowercased()] ?? key["platform"].text
            device.since = key["created_at"].date
            device.isAsking = isAsking
            device.away = isNear ? 0 : used.map { max(0, now.timeIntervalSince($0)) / 86400 } ?? 0
            return device
        }
    }

    /// What a key's scopes come to, in the three ways a device is let in.
    public static func may(_ scopes: [String]) -> String {
        if scopes.contains("*") { return DeviceScope.everything.title }
        let areas = Set(scopes.map { $0.split(separator: ":").first.map(String.init) ?? $0 })
        if areas.allSatisfy({ $0.hasPrefix("shared") || $0.hasPrefix("host") || $0 == "uploads" }) { return DeviceScope.filesOnly.title }
        return DeviceScope.cantManage.title
    }

    public static func files(_ scopes: [String]) -> String {
        if scopes.contains("*") || scopes.contains(where: { $0.hasPrefix("*:") || $0.hasPrefix("host:") }) { return "everything" }
        let folders = scopes.compactMap { scope -> String? in
            let area = scope.split(separator: ":").first.map(String.init) ?? scope
            return area.hasPrefix("shared/") ? area : nil
        }
        if !folders.isEmpty { return "only " + folders.joined(separator: ", ") }
        return scopes.contains { $0.hasPrefix("shared") } ? "shared" : "none"
    }

    /// The scopes that a new device is offered.
    public static func scopes(for scope: DeviceScope) -> [String] {
        switch scope {
        case .everything: ["*"]
        case .cantManage: ["*:write"]
        case .filesOnly: ["shared:write", "uploads:write"]
        }
    }

    // MARK: Work

    /// A conversation with a Working Agent as a piece of work, before what was said in it is known.
    public static func work(_ conversation: JSON, home: String, giver: Giver? = nil) -> Work {
        let metadata = conversation["metadata"]
        let agent = conversation["agent"]
        let place = agent["workspace"].string ?? metadata["workspace"].string ?? ""
        let folder = short(place, home: home)
        // Work that began without a folder has one from Starfen. Such folders are told as one place.
        let isOwn = place.hasSuffix("/workspaces/" + conversation["id"].text)
        let more = agent["folders"].array.compactMap(\.string) + (agent["folders"].isNull ? metadata["folders"].text.split(separator: "\n").map(String.init) : [])
        var work = Work(
            id: conversation["id"].text, title: metadata["title"].string ?? "New work", agent: metadata["agent"].text,
            folder: isOwn ? "Temporary folder" : folder, moreFolders: more.map { short($0, home: home) },
            project: isOwn ? "" : folder,
            model: agent["model"].string ?? metadata["model"].text,
            effort: effort(agent["effort"].string) ?? effort(metadata["effort"].string) ?? .medium,
            permissions: permissions(metadata["permissions"].string),
            state: .idle, givenBy: metadata["given_by"].isNull ? nil : giver,
            session: metadata["session"].text
        )
        if let used = agent["context"]["used"].double, let limit = agent["context"]["limit"].double, limit > 0 {
            work.context = min(1, max(0, used / limit))
        }
        if let used = agent["quota"]["limits"].array.compactMap({ $0["used"].double }).max() {
            work.plan = min(1, max(0, used / 100))
        }
        if let cost = agent["quota"]["cost"].double, cost > 0 { work.cost = cost }
        work.background = tasks(agent)
        work.response = agent["response"].string
        work.commands = Commands.agents(agent["commands"])
        work.folderAwaySince = agent["workspace_trashed_at"].date
        work.beganAt = conversation["created_at"].date
        work.changedAt = work.beganAt
        work.state = switch agent["status"].text {
        case "working", "waiting": .working(doing: "Working", progress: nil)
        default: work.response == nil ? .idle : .done(summary: agent["error"].isNull ? "Done" : Work.failure)
        }
        work.wentWrong = work.state.isDone && !agent["error"].isNull
        return work
    }

    /// What goes on in the background of an agent, maybe in a session outside of Starfen.
    static func tasks(_ agent: JSON, home: String? = nil) -> [SideTask] {
        agent["background"].array.map { task in
            SideTask(
                id: task["id"].text, title: task["description"].text, detail: "",
                status: SideTask.Status(rawValue: task["status"].text) ?? .inProgress,
                startedAt: task["started_at"].date, home: home, command: task["command"].string, kind: SideTask.Kind(rawValue: task["kind"].text)
            )
        }
    }

    /// What one of them wrote or did so far, from what the server answers about it. A helper's steps are told as an agent's own.
    public static func wrote(_ about: JSON, in folder: String, home: String) -> SideTask.Told {
        SideTask.Told(
            output: about["output"].string, asked: about["asked"].string,
            steps: about["steps"].array.map { step(["action": $0, "status": $0["status"]], in: folder, home: home) },
            isOver: about["status"].text == "completed"
        )
    }

    /// A conversation's metadata with some of it changed, and an empty value taken out.
    /// The server takes metadata whole: what isn't sent along is gone, the title and the folder too.
    public static func metadata(_ conversation: JSON, with changes: [String: String]) -> [String: String] {
        var whole = conversation["metadata"].object.compactMapValues(\.string)
        for (name, value) in changes { whole[name] = value.isEmpty ? nil : value }
        return whole
    }

    /// How much of the user's plan an agent has used, as far as a conversation tells it without being asked.
    public static func usage(_ conversation: JSON) -> Usage {
        Usage(conversation["agent"]["quota"])
    }

    /// The words of a message, whoever said them. What isn't words is told in a few.
    /// What the user wrote in a message, without what came with it: that is told by `Attachment.given`.
    public static func written(_ message: JSON) -> String {
        if let text = message["content"].string { return text }
        return message["content"].array.compactMap { part in
            ["input_text", "text"].contains(part["type"].text) ? part["text"].string : nil
        }
        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func words(_ message: JSON) -> String {
        if let text = message["content"].string { return text }
        return message["content"].array.compactMap { part -> String? in
            switch part["type"].text {
            case "input_text", "output_text", "text": part["text"].string
            case "input_image": "[a picture]"
            case "input_file": part["filename"].string.map { "[\($0)]" } ?? "[a file]"
            default: nil
            }
        }
        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One item of a conversation as a thing in the stream. Nil for what the stream doesn't show.
    public static func item(_ json: JSON, in folder: String, home: String) -> WorkItem? {
        let id = json["id"].text
        switch json["type"].text {
        case "message":
            let text = words(json)
            if json["role"].text == "user" { return WorkItem(id: id, .said(written(json), whileWorking: false), files: Attachment.given(with: json)) }
            return text.isEmpty ? nil : WorkItem(id: id, .answer(text))
        case "reasoning":
            let text = json["summary"].array.compactMap { $0["text"].string }.joined(separator: "\n")
            return text.isEmpty ? nil : WorkItem(id: id, .thought(text))
        case "mcp_call":
            return WorkItem(id: id, .step(step(json, in: folder, home: home)))
        case "compaction":
            let text = json["summary"].array.compactMap { $0["text"].string }.joined(separator: "\n")
            return WorkItem(id: id, .thought(text.isEmpty ? "Summed up what came before." : "Summed up what came before: \(text)"))
        default:
            return nil
        }
    }

    /// The tool that an agent uses after an event of its answer: one that begins, until it ends or the answer does.
    public static func toolNow(after event: StreamEvent, was: Step?, home: String) -> Step? {
        switch event.name {
        case "response.output_item.added", "response.output_item.done":
            let item = event.data["item"]
            guard item["type"].text == "mcp_call" else { return was }
            guard event.name.hasSuffix("added") else { return nil }
            var step = step(item, in: "", home: home)
            step.isNow = true
            return step
        case "response.completed", "response.incomplete", "response.failed":
            return nil
        default:
            return was
        }
    }

    /// What an agent did, from the `action` that every agent's calls are told in.
    public static func step(_ call: JSON, in folder: String, home: String) -> Step {
        let action = call["action"]
        let changes = action["changes"].array
        var type = action["type"].string ?? "other"
        var about = action["about"].text
        let paths = action["paths"].array.compactMap(\.string)
        switch type {
        case "edit":
            if !changes.isEmpty, changes.allSatisfy({ $0["type"].text == "create_file" }) { type = "create" }
            if !changes.isEmpty, changes.allSatisfy({ $0["type"].text == "delete_file" }) { type = "delete" }
            about = told(paths.first ?? about, in: folder, home: home)
        case "read":
            about = told(paths.first ?? about, in: folder, home: home)
        case "todo":
            let progress = todo(about)
            about = progress.map { "\($0.done) of \($0.total) done" } ?? about.firstLine
        case "plan":
            // A plan is written in Markdown, and its first line is often a heading.
            about = about.plain.firstLine
        case "delegate", "ask":
            about = about.firstLine
        default:
            about = about.firstLine
        }
        let skill = SkillWish(call)
        if let skill { (type, about) = (skill.step, skill.name) }
        var step = Step(type: type, about: about, isNow: call["status"].text == "in_progress")
        step.isUnfinished = call["status"].text == "incomplete"
        step.computer = action["computer"].string
        if ["read", "edit", "create"].contains(type) { step.files = paths.compactMap { whole($0, in: folder, home: home) } }
        if type == "ask" { step.answer = answer(to: call) }
        if paths.count > 1 { step.more = "and \(paths.count - 1) more" }
        if !changes.isEmpty {
            let lines = changes.flatMap { $0["diff"].text.split(separator: "\n", omittingEmptySubsequences: false) }
            // A side that nothing happened on isn't told: "+3", not "+3 −0".
            let added = lines.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
            let removed = lines.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count
            step.added = added > 0 || removed == 0 ? added : nil
            step.removed = removed > 0 ? removed : nil
        }
        if call["status"].text == "failed" {
            let said = call["error"]["content"].array.compactMap { $0["text"].string }.joined(separator: " ").withoutColors
            // What the user didn't allow is told to the agent as a failure. Here it is what it was.
            let refusals = ["The user said no", "The user didn’t choose", "The user didn't choose", "The user doesn’t want to proceed", "The user doesn't want to proceed"]
            if said.hasPrefix("The user hasn't decided") {
                step.problem = Step.undecided
            } else if refusals.contains(where: said.hasPrefix) {
                step.problem = Step.saidNo
            } else {
                step.problem = said.isEmpty ? "It didn’t work." : said.firstLine
            }
        }
        return step
    }

    /// What the user answered to a question, where the agent was told it as Claude Code tells it: "question"="answer".
    static func answer(to call: JSON) -> String {
        let told = call["output"].text
        guard !told.isEmpty else { return "" }
        let questions = ((try? JSON(text: call["arguments"].text)) ?? .null)["questions"].array.map { $0["question"].text }
        var answers: [String] = []
        for question in questions where !question.isEmpty {
            guard let start = told.range(of: "\"\(question)\"=\"") else { continue }
            let rest = told[start.upperBound...]
            // An answer may hold quotes of its own. It ends where the next question begins, or where the sentence goes on.
            var end = rest.endIndex
            for other in questions where other != question && !other.isEmpty {
                if let next = rest.range(of: "\", \"\(other)\"=\""), next.lowerBound < end { end = next.lowerBound }
            }
            if end == rest.endIndex {
                guard let close = rest.range(of: "\". You can now", options: .backwards)?.lowerBound ?? rest.lastIndex(of: "\"") else { continue }
                end = close
            }
            answers.append(String(rest[..<end]))
        }
        return answers.joined(separator: " · ")
    }

    /// How far a list of things to do is: the lines that are ticked, of all its lines.
    public static func todo(_ list: String) -> Progress? {
        let lines = list.split(separator: "\n").filter { $0.hasPrefix("- [") }
        guard !lines.isEmpty else { return nil }
        return Progress(done: lines.filter { $0.hasPrefix("- [x]") || $0.hasPrefix("- [X]") }.count, total: lines.count)
    }

    /// What some items of a conversation tell: its stream, its points, the changes, and how far a list of things to do is.
    public typealias History = (items: [WorkItem], checkpoints: [Checkpoint], changes: [FileChange], progress: Progress?)

    /// The stream of some items, the points to go back to, and the files that changed since the user last spoke,
    /// or since the point that `since` names. `isBeginning` is false if the conversation began before all of this.
    public static func history(
        _ items: [JSON], in folder: String, home: String, isGiven: Bool = false, since: String? = nil,
        before: [JSON] = [], isBeginning: Bool = true
    ) -> History {
        var stream: [WorkItem] = []
        var points: [Checkpoint] = []
        var calls: [JSON] = []
        var begins: [String: Int] = [:]
        var last = 0
        var progress: Progress?
        var isFirst = isBeginning
        var decisions = DecisionsRead(folder: short(folder, home: home), home: home)
        // What is known from `before` the items isn't shown. It counts for the points and for the changes.
        for (json, isShown) in before.map({ ($0, false) }) + items.map({ ($0, true) }) {
            if decisions.take(json) { continue }
            guard var item = item(json, in: folder, home: home) else { continue }
            if case .said(let text, _) = item.kind {
                // What was said instead of an answer is a message too for some agents.
                if let last = stream.last, Decided.isAnswer(last.id), last.says(text) { stream.removeLast() }
                // What a Personal Agent gave is the task, not something the user said.
                if isGiven, isFirst { item.kind = .task(text) }
                let opens = isBeginning && points.isEmpty
                points.append(Checkpoint(id: item.id, time: json["at"].date, title: opens ? text.brief.clipped(40) : "before “\(text.brief.clipped(24))”"))
                begins[item.id] = calls.count
                last = calls.count
            }
            isFirst = false
            if json["type"].text == "mcp_call" {
                calls.append(json)
                if json["action"]["type"].text == "todo" { progress = todo(json["action"]["about"].text) ?? progress }
            }
            if isShown { stream += WorkItem.call(item, decisions.about(item.id)) }
        }
        let from = since.flatMap { begins[$0] } ?? last
        return (WorkItem.distinct(stream), points, changes(in: Array(calls[from...]), folder: folder, home: home), progress)
    }

    /// What is shown of a piece of work that goes on, with what was read from further back put above it.
    /// What is shown stays as it is: the answer that is on its way is told there, and not yet in what was read.
    public static func joined(_ shown: [WorkItem], above read: [WorkItem]) -> [WorkItem] {
        WorkItem.distinct(Pages.put(read, above: shown))
    }

    /// The files that some calls changed, each once, with its lines.
    public static func changes(in calls: [JSON], folder: String, home: String) -> [FileChange] {
        var files: [FileChange] = []
        // A change that was refused, or still waits for a yes, didn't happen to the file.
        let done = calls.filter { !["failed", "incomplete"].contains($0["status"].text) }
        for change in done.flatMap({ $0["action"]["changes"].array }) {
            let path = told(change["path"].text, in: folder, home: home)
            let lines = diff(change["diff"].text)
            let added = lines.filter { $0.kind == .added }.count, removed = lines.filter { $0.kind == .removed }.count
            if let index = files.firstIndex(where: { $0.path == path }) {
                files[index].added += added
                files[index].removed += removed
                files[index].lines += lines
            } else {
                files.append(FileChange(path: path, added: added, removed: removed, isNew: change["type"].text == "create_file", lines: lines))
            }
        }
        return files
    }

    /// The lines of a diff, each with its number in the file as it is now.
    public static func diff(_ text: String) -> [DiffLine] {
        var lines: [DiffLine] = []
        var number = 1
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("@@") {
                // "@@ -3,2 +5,4 @@" begins at line 5 of the new file.
                if let plus = line.split(separator: " ").first(where: { $0.hasPrefix("+") }), let start = Int(plus.dropFirst().split(separator: ",").first ?? "") {
                    // A number that no file has lines for would run over when it is counted on.
                    number = min(max(start, 0), 1_000_000_000)
                }
            } else if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("\\") {
                continue
            } else if line.hasPrefix("+") {
                lines.append(DiffLine(number, String(line.dropFirst()), .added))
                number += 1
            } else if line.hasPrefix("-") {
                lines.append(DiffLine(number, String(line.dropFirst()), .removed))
            } else {
                lines.append(DiffLine(number, String(line.hasPrefix(" ") ? line.dropFirst() : line), .same))
                number += 1
            }
        }
        return lines
    }

    // MARK: The Personal Agent

    /// The Personal Agent as its own route tells it, without what was said.
    public static func personal(_ json: JSON, connections: [JSON] = [], providers: JSON = .null, now: Date, zone: TimeZone = .current) -> PersonalAgent {
        let settings = json["settings"]
        var agent = PersonalAgent(
            name: json["called"].string ?? json["name"].string ?? "Starfen", emoji: json["emoji"].text, calls: json["calls"].text,
            isAwake: true, next: json["next"]["at"].date,
            thinking: Thinking(json, providers: providers),
            shortestSleep: settings["wake"]["min"].int ?? 30, longestSleep: settings["wake"]["max"].int ?? 240
        )
        agent.nextTitle = json["next"]["title"].text.lowercasedFirst
        agent.speaksEvery = settings["contact"]["min"].int
        agent.silentFor = settings["contact"]["max"].int
        agent.looksAround = settings["looks_around"].bool ?? true
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = zone
        let time: (Date) -> String = { date in
            let parts = clock.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        for (id, plan) in json["automations"].object.sorted(by: { ($0.value["next"].double ?? .infinity) < ($1.value["next"].double ?? .infinity) }) {
            let next = plan["next"].date
            var one = Plan(
                id: id, time: plan["at"].string ?? next.map(time) ?? "", title: plan["title"].text, detail: plan["when"].text.lowercasedFirst,
                isOwn: plan["built_in"].bool ?? false, isOn: plan["on"].bool ?? true
            )
            one.task = plan["task"].text
            one.cron = plan["cron"].string
            one.canChange = plan.object["cron"] != nil
            // It tells them for the time that it was asked about, and nothing without that.
            one.times = plan["times"].array.compactMap(\.date)
            one.next = next
            one.last = plan["last"].date
            agent.plans.append(one)
            // The arc of the day shows when it woke up today, and when it will.
            for (moment, isPast) in [(plan["last"].date, true), (next, false)] {
                guard let moment, clock.isDate(moment, inSameDayAs: now), plan["on"].bool != false else { continue }
                agent.wakes.append(Wake(id: "\(id).\(Int(moment.timeIntervalSince1970))", time: moment, title: plan["title"].text, outcome: isPast ? "done" : "", isQuiet: isPast))
            }
        }
        agent.wakes.sort { $0.time < $1.time }
        agent.memory = Remembering(json["memory"])
        agent.scopes = json["scopes"].array.filter { !$0["id"].text.hasPrefix("mcp_") }.map { scope in
            var one = Scope(id: scope["id"].text, title: scope["name"].text, about: scope["description"].text, trust: trust(scope))
            one.unasked = Set(scope["tools"].array.filter { $0["always"].bool == true }.compactMap { $0["id"].string })
            return one
        }
        agent.services = connections.map { connection in
            let scope = json["scopes"].array.first { $0["id"].text == connection["id"].text }
            return Service(
                id: connection["id"].text, name: connection["name"].text,
                host: connection["command"].string ?? connection["url"].string.map(host) ?? "",
                isConnected: connection["status"].text == "connected",
                tools: (scope?["tools"].array ?? []).map { tool in
                    Service.Tool(title: tool["name"].string ?? tool["id"].text, trust: tool["on"].bool == false ? .off : tool["always"].bool == true ? .decide : tool["changes"].bool == true ? .ask : .look)
                }
            )
        }
        return agent
    }

    /// How far a scope lets it go: off, look, ask first, or decide.
    public static func trust(_ scope: JSON) -> Trust {
        guard scope["on"].bool != false else { return .off }
        return switch scope["level"].text {
        case "look": .look
        case "ask": .ask
        default: .decide
        }
    }

    /// The same, as a change to send.
    public static func patch(for trust: Trust) -> JSON {
        switch trust {
        case .off: ["on": false]
        case .look: ["on": true, "level": "look"]
        // Whoever chooses this wants to be asked: what they once said "always" to asks again too.
        case .ask: ["on": true, "level": "ask", "always": .null]
        case .decide: ["on": true, "level": "free"]
        }
    }

    /// The conversation with the Personal Agent: what both said, what the user decided, where it handed work on, and where
    /// it summed up.
    public static func thread(_ items: [JSON], in world: World) -> [Said] {
        var decisions = DecisionsRead(folder: "", home: world.machine.home)
        return items.reduce(into: []) { thread, json in
            guard !decisions.take(json) else { return }
            let decided = decisions.about(json["id"].text)
            if let line = line(json, decided.first) {
                // Words that came with files are both an answer and a message.
                if let last = thread.last, Decided.isAnswer(last.id), last.says(line) { thread.removeLast() }
                thread.append(line)
            } else {
                for one in decided { thread += Said.decided(one, in: world) }
            }
        }
    }

    /// One item as a line of that. Nil for what isn't one by itself.
    private static func line(_ json: JSON, _ decided: Decided?) -> Said? {
        let id = json["id"].text
        switch json["type"].text {
        case "message":
            if json["role"].text == "user" {
                let (text, files) = (written(json), Attachment.given(with: json))
                return text.isEmpty && files.isEmpty ? nil : Said(id: id, .user(text), time: json["at"].date, files: files)
            }
            let text = words(json)
            guard !text.isEmpty else { return nil }
            return Said(id: id, .agent(text, points: [], wokeBy: ""), time: json["at"].date)
        case "mcp_call":
            guard let handing = Handing(json), let work = json["action"]["conversation"].string else { return nil }
            var handoff = Handoff(
                work: work, agent: handing.agent, title: handing.title.isEmpty ? handing.text.brief.clipped(40) : handing.title, task: handing.text,
                folder: "", permissions: .ask, model: "", effort: .medium, status: json["status"].text == "in_progress" ? "It’s on it." : ""
            )
            (handoff.kind, handoff.decision) = (handing.kind, decided?.decision)
            // It is the line that asked for it.
            return Said(id: json["approval_request_id"].string.map { "need.\($0)" } ?? id, .handoff(handoff), time: decided?.at)
        case "compaction":
            // Nothing kept of what came before: it didn't sum that up, it began afresh.
            if json["tokens"]["after"].double == 0 { return Said(id: id, .afresh, time: json["at"].date) }
            let text = json["summary"].array.compactMap { $0["text"].string }.joined(separator: " ")
            return text.isEmpty ? nil : Said(id: id, .summary(text))
        default:
            return nil
        }
    }

    // MARK: Files and what was found

    public static func entries(_ list: [DavEntry], clock: Clock) -> [FileEntry] {
        let sizes = ByteCountFormatter()
        sizes.countStyle = .file
        return FileEntry.distinct(list.compactMap { entry in
            let name = entry.name
            guard !FileNames.isJunk(name) else { return nil }
            var file = FileEntry(name: name, kind: FileEntry.kind(of: name, isFolder: entry.isFolder))
            file.note = note(entry.isFolder ? nil : entry.size, entry.changed, sizes, clock)
            file.changed = entry.changed
            file.bytes = entry.isFolder ? 0 : entry.size
            // The tag tells a change within a second. Without one, the time and the size have to do.
            file.version = entry.isFolder ? "" : entry.tag.isEmpty ? "\(entry.changed?.timeIntervalSince1970 ?? 0)|\(entry.size)" : entry.tag
            return file
        })
    }

    /// The files that were given to agents. Each lies in a folder of its own, and may be called like another one.
    public static func given(_ uploads: [JSON], clock: Clock) -> [FileEntry] {
        let sizes = ByteCountFormatter()
        sizes.countStyle = .file
        return FileEntry.distinct(uploads.map { upload in
            let name = upload["filename"].text, bytes = upload["bytes"].int ?? 0
            var file = FileEntry(name: name, kind: FileEntry.kind(of: name))
            (file.changed, file.bytes, file.given, file.key) = (upload["created_at"].date, bytes, upload["id"].text, upload["id"].text)
            file.note = note(bytes, file.changed, sizes, clock)
            // It never changes: another one of the same name is another file.
            file.version = upload["id"].text
            if let path = upload["path"].string { file.address = "/host" + path }
            return file
        })
    }

    /// A file of this Mac, as a server would list it. Nil if there is none.
    public static func entry(at url: URL, as address: String, clock: Clock) -> FileEntry? {
        guard let about = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]) else { return nil }
        let listed = DavEntry(path: address, isFolder: about.isDirectory ?? false, size: about.fileSize ?? 0, changed: about.contentModificationDate)
        var entry = entries([listed], clock: clock).first
        entry?.address = address
        return entry
    }

    /// How large something is, and how long ago it was changed.
    private static func note(_ bytes: Int?, _ changed: Date?, _ sizes: ByteCountFormatter, _ clock: Clock) -> String {
        [bytes.map { sizes.string(fromByteCount: Int64($0)) }, changed.map(clock.ago)].compactMap { $0 }.joined(separator: " · ")
    }

    public static func hits(_ results: [JSON], clock: Clock) -> [Hit] {
        results.map { result in
            let when = result["at"].date.map { "\(clock.shortDay($0)) · \(clock.time($0))" } ?? ""
            return Hit(
                id: result["id"].text, kind: .said, text: result["text"].text.brief.clipped(140),
                note: [result["title"].text, when].filter { !$0.isEmpty }.joined(separator: " · "), target: result["conversation"].text
            )
        }
    }
}

extension [String] {
    /// All of them in one line: "one, two, and three".
    public var inWords: String { count < 3 ? joined(separator: " and ") : dropLast().joined(separator: ", ") + ", and " + self[count - 1] }
}

extension String {
    /// The text without the marks that color it in a terminal.
    public var withoutColors: String {
        replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
    }

    /// The first line of some text.
    public var firstLine: String {
        split(separator: "\n", omittingEmptySubsequences: true).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// What a copy of something with this name is called.
    public var again: String {
        // A full stop goes, also the wide one of Chinese and Japanese.
        let name = trimmingCharacters(in: CharacterSet(charactersIn: " .…\u{3002}"))
        return name.hasSuffix(", again") ? name : "\(name), again"
    }

    /// The text, or its start and "…" if it's longer than some letters.
    public func clipped(_ most: Int) -> String {
        count > most ? prefix(most - 1).trimmingCharacters(in: .whitespaces) + "…" : self
    }

    /// A folder's path, or where it begins and its last two folders if it's longer than some letters.
    public func briefPath(_ most: Int = 36) -> String {
        let parts = split(separator: "/", omittingEmptySubsequences: true)
        guard count > most, parts.count > 3 else { return self }
        let head = hasPrefix("/") ? "/" + parts[0] : String(parts[0])
        return head + "/…/" + parts.suffix(2).joined(separator: "/")
    }

    /// The same words, as they stand in the middle of a line. A name in capitals stays as it is.
    public var lowercasedFirst: String {
        guard let first, first.isUppercase, dropFirst().first?.isLowercase != false else { return self }
        return first.lowercased() + dropFirst()
    }

    /// The same words, as they begin a line.
    public var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }

    /// As a sentence of its own, with a full stop if nothing else ends it.
    public var ended: String { last.map { $0 == "…" || $0.endsSentence } ?? true ? self : self + "." }
}
