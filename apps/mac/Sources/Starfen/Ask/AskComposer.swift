import StarfenKit
import SwiftUI

/// Who an ask goes to: the Personal Agent, or one Working Agent.
enum AskTarget: Hashable {
    case personal
    case agent(String)
}

/// One sentence to an agent: from anywhere with ⌥Space, to the Personal Agent or a Working Agent.
/// In the window, ⌘N begins new work with it, which only a Working Agent takes.
struct AskComposer: View {
    @State var target: AskTarget
    /// What goes along: files that were dropped here, or that Finder handed over.
    @State var files: [URL] = []
    @State var text = ""
    /// Whether the Personal Agent is one to ask here. It isn't where new work begins.
    var offersPersonal = true
    var close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// The folder that was chosen here. nil until one is, and empty for a temporary one.
    @State private var folder: String?
    @State private var isOver = false
    @FocusState private var isFocused: Bool

    private var agents: [WorkingAgent] { model.world.agents.filter(\.isOn) }
    private var targets: [AskTarget] { (offersPersonal ? [.personal] : []) + agents.map { .agent($0.id) } }

    /// The folder that work begins in: the one that was chosen, else the one it was asked for in, else where the open
    /// work is. Empty means that it gets a temporary one.
    private var place: String { folder ?? (offersPersonal ? nil : model.board.beginsIn) ?? model.currentOutline?.project ?? "" }

    /// The folders that work was in lately, and those that the Personal Agent's work may go to.
    private var known: [String] { model.world.likelyFolders() }

    /// A Working Agent that the sentence names, for the Personal Agent to hand it to.
    private var named: WorkingAgent? {
        let words = text.lowercased()
        return agents.first { words.contains($0.name.lowercased()) }
    }

    /// Who gets it when the user skips the Personal Agent.
    private var direct: WorkingAgent? {
        if case .agent(let id) = target, let agent = model.world.agent(id) { return agent }
        return named ?? agents.first
    }

    private var light: Light { target == .personal ? .violet : .green }

    var body: some View {
        let personal = model.world.personal
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    switch target {
                    case .personal: Orb(emoji: personal.emoji, size: 32).transition(.swaps)
                    case .agent(let id): AgentIcon(agent: id, name: model.world.agent(id)?.name ?? "", size: 32).id(id).transition(.swaps)
                    }
                }
                HintField(target == .personal ? "Ask \(personal.name) anything" : "What should it do?", text: $text, axis: .vertical)
                    .font(.ui(20, .medium))
                    .tracking(-0.3)
                    .lineLimit(1...4)
                    .tint(light.color)
                    .focused($isFocused)
                    .onReturn { send() }
                    .onKeyPress(.tab) {
                        guard !FieldDrops.isComposing else { return .ignored }
                        turn()
                        return .handled
                    }
                    .onKeyPress(keys: [.return]) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        sendStraight()
                        return .handled
                    }
            }
            // Who gets it, where that begins, and what goes along: each has a line of its own.
            // The Personal Agent isn't in a folder. If it hands work on, its card asks where that goes.
            VStack(alignment: .leading, spacing: 8) {
                line("To") {
                    Flow(spacing: 6) { ForEach(targets, id: \.self) { chip($0) } }
                }
                if target == .personal {
                    line("With") {
                        Flow(spacing: 6) {
                            ForEach(files, id: \.self) { given($0).transition(.opacity) }
                            addFiles
                        }
                    }
                    .transition(.swaps)
                } else {
                    line("In") {
                        HStack(spacing: 8) {
                            folders
                            Spacer(minLength: 0)
                            addFiles
                        }
                    }
                    .transition(.swaps)
                    if !files.isEmpty {
                        line("With") {
                            Flow(spacing: 6) { ForEach(files, id: \.self) { given($0).transition(.opacity) } }
                        }
                        .transition(.unfolds)
                    }
                }
            }
            .padding(.top, 14)
            if target != .personal, model.farFolder != nil, model.folderAsk == nil {
                FarFolderList { folder = $0 }
                    .padding(.top, 12)
                    .transition(.opacity)
            }
            HStack(spacing: 11) {
                Image(systemName: target == .personal ? "arrow.left.arrow.right" : "arrow.right").font(.system(size: 13, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(theme.text(light))
                Text(rich(explanation, strong: theme.text, size: 13)).font(.ui(13)).lineSpacing(2.5).foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .turns(explanation)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: send) {
                    HStack(spacing: 6) {
                        Text("Send")
                        Text("↩").font(.round(10.5, .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(target == .personal ? Color.white.opacity(0.2) : Color.black.opacity(0.14)))
                    }
                }
                .buttonStyle(.star(target == .personal ? .violet : .go, size: .regular))
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.init(top: 10, leading: 13, bottom: 10, trailing: 10))
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(light.color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(light.color.opacity(0.4), lineWidth: 1))
            .padding(.top, 12)
            Flow(spacing: 16, lineSpacing: 6) {
                hint("⇥", "change who")
                if let direct, target == .personal {
                    hint("⌘↩", "straight to \(direct.name)").turns(direct.id).transition(.opacity)
                        .help(place.isEmpty ? "It begins in a temporary folder." : "It begins in \(place).")
                }
                // Talking is to the Personal Agent, which isn't asked where new work begins.
                if offersPersonal { hint("hold ⌥Space", "talk instead") }
                hint("esc", "never mind")
            }
            .padding(.top, 11)
        }
        .padding(.init(top: 14, leading: 16, bottom: 12, trailing: 16))
        .frame(width: 612)
        .glass(.solid, radius: 26)
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Brand.glacier.opacity(isOver ? 0.8 : 0), lineWidth: 2)
                .animation(Motion.quick, value: isOver)
        }
        .onDrop(of: [.fileURL], isTargeted: $isOver) { providers in
            take(providers)
            return true
        }
        // Escape first puts the list of folders away, and then the whole question.
        .onExitCommand {
            if target != .personal, model.farFolder != nil, model.folderAsk == nil {
                withAnimation(Motion.fold) { model.farFolder = nil }
            } else {
                close()
            }
        }
        .onDisappear { if model.folderAsk == nil { model.farFolder = nil } }
        .takesKeys($isFocused)
        .animation(Motion.quick, value: target)
        // Whoever is named in the sentence gets it, and that may change with each letter.
        .animation(Motion.quick, value: named?.id)
        .animation(Motion.fold, value: files)
        .animation(Motion.fold, value: model.farFolder == nil)
    }

    private func line(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 8) {
            GroupLabel(name).frame(width: 28, height: 28, alignment: .leading)
            content().frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        }
    }

    private var folders: some View { FolderMenu(place: place, known: known) { folder = $0 } browse: { chooseFolder() } }

    private var addFiles: some View {
        Button(action: chooseFiles) {
            HStack(spacing: 5) {
                Image(systemName: "paperclip").font(.system(size: 11, weight: .medium))
                Text("Add files")
            }
        }
        .buttonStyle(.star(.plain, size: .small))
        .help("Give files with it. They can be dropped here too.")
    }

    /// A file that goes along, which a click takes out again.
    private func given(_ file: URL) -> some View {
        Button {
            files.removeAll { $0 == file }
        } label: {
            HStack(spacing: 6) {
                Text(file.lastPathComponent).font(.ui(12, .medium)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(theme.text3)
            }
            .frame(maxWidth: 240)
            .fixedSize()
            .padding(.leading, 11).padding(.trailing, 9).frame(height: 28)
            .background(Capsule().fill(theme.ink.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .help("Leave \(file.lastPathComponent) out")
        .accessibilityLabel("Leave \(file.lastPathComponent) out")
    }

    private func chip(_ one: AskTarget) -> some View {
        let isOn = one == target
        let tint: Color = one == .personal ? Brand.violet : Brand.green
        return Button {
            target = one
            isFocused = true
        } label: {
            HStack(spacing: 6) {
                switch one {
                case .personal:
                    Orb(emoji: model.world.personal.emoji, size: 19)
                    Text(model.world.personal.name)
                case .agent(let id):
                    AgentIcon(agent: id, name: model.world.agent(id)?.name ?? "", size: 19)
                    Text(model.world.agent(id)?.name ?? id)
                }
            }
            .font(.ui(12, .semibold))
            .foregroundStyle(isOn ? theme.text : theme.text2)
            .padding(.leading, 5).padding(.trailing, 10)
            .frame(height: 28)
            .background(Capsule().fill(isOn ? tint.opacity(0.22) : theme.ink.opacity(0.08)))
            .overlay(Capsule().strokeBorder(tint.opacity(isOn ? 0.6 : 0), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .fixedSize()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func hint(_ keys: String, _ words: String) -> some View {
        HStack(spacing: 5) {
            Kbd(keys)
            Text(words).font(.ui(11)).foregroundStyle(theme.text3)
        }
        .fixedSize()
    }

    /// What happens when it is sent, said before it is. Where it begins stands right above.
    private var explanation: String {
        let name = model.world.personal.name
        switch target {
        case .personal:
            if let named { return "\(name) hands this to **\(named.name)**. You say yes once before it starts." }
            return "**\(name)** takes it from here. If it hands work on, you say yes once before that starts."
        case .agent(let id):
            guard let agent = model.world.agent(id) else { return "" }
            return "**\(agent.name)** starts right away. \(agent.permissions.promise)."
        }
    }

    /// The next one in the row: Tab goes around.
    private func turn() {
        let all = targets
        guard let index = all.firstIndex(of: target) else { return }
        target = all[(index + 1) % all.count]
    }

    private func send() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        switch target {
        case .personal:
            // One message: what goes along, and the sentence about it.
            model.say(words, with: files, to: nil)
            model.tab = .fen
            model.fenView = .today
        case .agent(let id):
            begin(id, words)
        }
        close()
    }

    private func sendStraight() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let direct else { return }
        begin(direct.id, words)
        close()
    }

    private func begin(_ agent: String, _ words: String) {
        var words = words
        // On this Mac the files go with the sentence as the paths they have. Another computer gets copies of them.
        let isFar = model.reach != nil
        if !files.isEmpty, !isFar {
            words += "\n\n" + files.map(\.path).joined(separator: "\n")
        }
        model.perform(.newWork(agent: agent, folder: place, text: words, files: isFar ? files : []))
    }

    private func chooseFolder() {
        // The agent works where Starfen runs. If that is another computer, its folders are the ones to choose among.
        if model.reach != nil {
            withAnimation(Motion.fold) { model.farFolder = Live.full(place.isEmpty ? "~" : place, home: model.world.machine.home) }
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Begin here"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        folder = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Give"
        guard panel.runModal() == .OK else { return }
        files.append(contentsOf: panel.urls.filter { !files.contains($0) })
    }

    private func take(_ providers: [NSItemProvider]) {
        Task {
            for provider in providers {
                var found: URL?
                if let url = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? URL {
                    found = url
                } else if let data = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? Data {
                    found = URL(dataRepresentation: data, relativeTo: nil)
                }
                if let found, !files.contains(found) { files.append(found) }
            }
        }
    }
}

/// New work, in the window: the same sentence, begun with a Working Agent.
/// The Personal Agent has a place of its own, and isn't one of the agents that work begins with.
struct NewWorkPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let on = model.world.agents.filter(\.isOn)
        Group {
            if let agent = on.first(where: { $0.id == model.board.beginsWith ?? model.currentOutline?.agent }) ?? on.first {
                AskComposer(target: .agent(agent.id), offersPersonal: false) { model.overlay = nil }
            } else {
                none
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 96)
    }

    /// Without a Working Agent that is on, there is nobody to begin with.
    private var none: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No Working Agent is on").font(.ui(17, .bold))
            Text("New work begins with a Working Agent, such as Claude Code. Turn one on under this computer, and it is here.")
                .font(.ui(13)).lineSpacing(2.5).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Not Now") { model.overlay = nil }
                    .buttonStyle(.star(.plain, size: .regular))
                Button("Show This Computer") { model.overlay = .machine }
                    .buttonStyle(.star(.go, size: .regular))
            }
            .padding(.top, 6)
        }
        .padding(.init(top: 16, leading: 18, bottom: 14, trailing: 16))
        .frame(width: 612)
        .glass(.solid, radius: 26)
        .onExitCommand { model.overlay = nil }
    }
}
