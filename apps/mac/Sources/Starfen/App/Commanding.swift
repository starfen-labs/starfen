import AppKit
import StarfenKit
import SwiftUI

/// What the user writes into a box: something to say, or a command after a slash.
extension AppModel {
    /// The commands that the box of a piece of work has, or the Personal Agent's when `work` is nil:
    /// the app's own, and the agent's.
    func commands(for work: Work?) -> (ours: [Command], agents: [Command]) {
        (Commands.ours(isPersonal: work == nil), work?.commands ?? world.personal.commands)
    }

    /// Sends what was written to a piece of work, or to the Personal Agent when `work` is nil.
    /// One of the app's own commands is done here. Everything else is for the agent, a command of its own too.
    func send(_ text: String, to work: String?) {
        let isPersonal = work == nil
        // One of the app's own commands takes no files: they stay for the message that comes after it.
        if let asked = Commands.parse(text), let command = Commands.ours(asked.name, in: Commands.ours(isPersonal: isPersonal)),
           run(command, more: asked.more, in: work) {
            return
        }
        // Its files stay with what was written, for when there is somebody to read them.
        if isPersonal, holdsForModel(text) { return }
        let box = work ?? AppModel.fenBox
        let files = attachments(in: box).filter { $0.state == .kept }
        attached[box] = nil
        if let work {
            perform(.say(work: work, text: text, files: files))
        } else {
            spokeToTalk()
            perform(.tell(text, files: files))
        }
    }

    /// Whether what was written for the Personal Agent waits in its box: nobody can think for it yet, and its card says
    /// so once more. A command goes on, as some need nobody to think: the server knows which.
    func holdsForModel(_ words: String) -> Bool {
        guard world.personal.thinking.needsModel, !words.hasPrefix("/") else { return false }
        pointsAtModel(keeping: words)
        return true
    }

    /// The card that asks for a model answers, at the end of the talk. Words that left the box are in it again if it is empty.
    func pointsAtModel(keeping words: String) {
        if fenDraft.isEmpty { fenDraft = words }
        spokeToTalk()
        askedForModel += 1
    }

    /// Opens the bubble for what is asked on the side of a talk, with what was typed for it so far, and gives it the keys.
    func openAside(in box: String, with words: String = "") {
        if draft(in: box).isEmpty { asideComes = (box, Date().addingTimeInterval(0.7)) }
        // Said first: a bubble that is new asks for it as it comes.
        focus = AppModel.asideKey(box)
        if asides[box] == nil { withAnimation(Motion.spring) { asides[box] = Aside() } }
        if !words.isEmpty { asides[box]?.draft += words }
    }

    /// Whether the bubble over a box is on its way, and hasn't got the keys yet.
    func isAsideComing(to box: String) -> Bool { asideComes.map { $0.box == box && Date() < $0.until } ?? false }

    /// The name that `focus` has when the bubble over a box is to take the keys.
    static func asideKey(_ box: String) -> String { "\(box)/aside" }

    /// The box of the talk that is in sight: the Personal Agent's, or that of the open work.
    var boxInSight: String? {
        switch tab {
        case .fen where fenView == .today: isCovered(AppModel.fenBox) ? nil : AppModel.fenBox
        case .work where !board.showsHistory: currentWork.flatMap { $0.elsewhere != nil || isCovered($0.id) ? nil : $0.id }
        default: nil
        }
    }

    /// Asks something on the side of a talk. What the agent does goes on, and it remembers nothing of this.
    func askAside(_ question: String, in work: String?) {
        let (box, id) = (work ?? AppModel.fenBox, UUID().uuidString)
        if asides[box] == nil { openAside(in: box) }
        withAnimation(Motion.fold) { asides[box]?.ask(question, id: id) }
        answerAside(id, in: work)
    }

    /// Has a question on the side answered, the first time or once more.
    func answerAside(_ id: String, in work: String?) {
        let box = work ?? AppModel.fenBox
        guard let source, let aside = asides[box] else { return }
        withAnimation(Motion.fold) { asides[box]?.take(.waits, to: id) }
        Task {
            let answer = await source.ask(aside, id, of: work.flatMap(world.work))
            withAnimation(Motion.fold) { asides[box]?.take(answer, to: id) }
        }
    }

    /// Lets the bubble burst, and what was asked in it is gone.
    func closeAside(in box: String) {
        asideComes = nil
        if asides[box] != nil { withAnimation(.easeOut(duration: AsideBubble.bursts)) { asides[box] = nil } }
    }

    private func draft(in box: String) -> String { box == AppModel.fenBox ? fenDraft : drafts[box] ?? "" }

    private func write(_ words: String, in box: String) {
        if box == AppModel.fenBox { fenDraft = words } else { drafts[box] = words }
        focus = box
    }

    /// Does one of the app's own commands. False if it is the agent's to do after all.
    private func run(_ command: Command, more: String, in id: String?) -> Bool {
        let work = id.flatMap(world.work)
        switch command.name {
        case "help":
            // The list of all of them opens on a slash alone.
            write("/", in: id ?? AppModel.fenBox)
        case "btw":
            if more.isEmpty { openAside(in: id ?? AppModel.fenBox) } else { askAside(more, in: id) }
        case "theme":
            choose(sky == .night ? .day : .night)
        case "copy":
            copyLastAnswer(of: work)
        case "memory":
            tab = .fen
            fenView = .mind
            mindTab = .memory
        case "model":
            guard let work else { return false }
            let names = world.agent(work.agent)?.models ?? []
            if let name = names.first(where: { $0.localizedCaseInsensitiveContains(more) }), !more.isEmpty {
                perform(.setModel(work: work.id, name))
            } else {
                overlay = .session
            }
        case "effort":
            guard let work else { return false }
            if let effort = Effort(rawValue: more.lowercased()) {
                perform(.setEffort(work: work.id, effort))
            } else {
                overlay = .session
            }
        case "clear":
            closeAside(in: id ?? AppModel.fenBox)
            guard let work else {
                perform(.clear)
                return true
            }
            // In the middle of something, the words go to the agent as they are: what it makes of them is its own. One that waits for
            // an answer is stopped by the server.
            guard !work.state.isWorking else { return false }
            perform(.startOver(work: work.id))
        case "usage":
            guard let work else { return false }
            showUsage(in: work.id, of: work.agent)
        case "permissions", "status":
            guard work != nil else { return false }
            overlay = .session
        case "plan":
            guard let work else { return false }
            plan(more, in: work)
        case "rename":
            guard let work else { return false }
            if more.isEmpty { startRenaming(work.id) } else { perform(.renameWork(work: work.id, to: more)) }
        case "resume":
            tab = .work
            board.showHistory()
        case "rewind", "diff":
            guard work != nil else { return false }
            workTab = .changes
        case "files":
            tab = .files
        case "add-dir":
            guard let work else { return false }
            if more.isEmpty {
                let name = agentName(for: work)
                chooseFolder(prompt: "It may use this", message: "Another folder that \(name) may use for this work") { [weak self] path in
                    self?.perform(.addFolder(work: work.id, path))
                }
            } else {
                perform(.addFolder(work: work.id, more.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))))
            }
        default:
            return false
        }
        return true
    }

    /// Has an agent plan before it changes anything, and tells it what. If it can't be held back right now, it isn't
    /// told either: the words go back into the box.
    private func plan(_ what: String, in work: Work) {
        guard let source else { return }
        Task {
            if work.permissions != .plan { await source.perform(.setPermissions(work: work.id, .plan), on: self) }
            guard !what.isEmpty else { return }
            if world.work(work.id)?.permissions == .plan {
                await source.perform(.say(work: work.id, text: what), on: self)
            } else if (drafts[work.id] ?? "").isEmpty {
                drafts[work.id] = "/plan \(what)"
            }
        }
    }

    /// Puts what the agent said last on the clipboard, and says so.
    private func copyLastAnswer(of work: Work?) {
        var last: String?
        if let work {
            for item in work.items.reversed() {
                if case .answer(let text) = item.kind {
                    last = text
                    break
                }
            }
        } else {
            for said in world.personal.thread.reversed() {
                if case .agent(let text, _, _) = said.kind {
                    last = text
                    break
                }
            }
        }
        guard let last, !last.isEmpty else {
            word = Word(id: "copy.\(Date().timeIntervalSince1970)", text: "It didn’t say anything yet.", detail: "Starfen")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last, forType: .string)
        word = Word(id: "copy.\(Date().timeIntervalSince1970)", text: "Copied its last answer.", detail: "Starfen")
    }

    /// Asks for files of this Mac, to give them to a piece of work, or to the Personal Agent when `work` is nil.
    func addFiles(to work: String?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Files and photos to go with what you say next"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        // They wait in the box, and go when the message does.
        attach(panel.urls, to: work ?? AppModel.fenBox)
        focus = work ?? AppModel.fenBox
    }
}
