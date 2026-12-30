import StarfenKit
import SwiftUI

/// The Personal Agent's mind: who it is, how far it may go, what it knows, and what it knows how to do.
/// One of these is on the page at a time, and each part of it can be read and changed.
struct FenMind: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let personal = model.world.personal
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageHead(title: "Mind", about: "Who \(personal.name) is, what it knows, and how far it may go.")
                Segments(selection: $model.mindTab, options: MindTab.allCases.map { .init(value: $0, title: $0.title) }, height: 34)
                    .fixedSize()
                    .padding(.bottom, 24)
                Group {
                    switch model.mindTab {
                    case .general:
                        WhoPane()
                        WakesPart()
                    case .models:
                        ModelsPage()
                    case .limits:
                        MayPane()
                        ServicesPane()
                    case .memory:
                        MemoryPage()
                    case .skills:
                        SkillsPane()
                    }
                }
                .transition(.swaps)
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 24)
            .column()
        }
        .scrollIndicators(.never)
        .fadesAtTop()
        // The page glides along with its rows. If only what is on it did, it would be as long as that will be at once, and jump.
        .animation(Motion.fold, value: WhoPane.Rows(model))
        .animation(Motion.fold, value: MayPane.Rows(model))
        .animation(Motion.fold, value: SkillsPane.Rows(model))
        .animation(Motion.fold, value: MemoryPage.Rows(model))
        .animation(Motion.fold, value: ModelsPage.Rows(model))
    }
}

private struct WhoPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var renames = false
    @State private var name = ""

    /// What stands on the page. The agent changes it itself, while the user may look at it.
    struct Rows: Equatable {
        private let words: [String]
        private let hasLook: Bool

        init(_ model: AppModel) {
            let personal = model.world.personal
            words = [personal.name, personal.vibe] + personal.soul.map { $0.text + $0.note }
            hasLook = model.looks.look != nil
        }
    }

    var body: some View {
        let personal = model.world.personal
        SettingsPart(title: "Who it is", foot: "Say “Be more playful from now on.” and it rewrites this itself.") {
            HStack(spacing: 15) {
                Orb(emoji: personal.emoji, size: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text(personal.name).font(.ui(27, .bold)).tracking(-0.7).lineLimit(1).turns(personal.name)
                    if !personal.vibe.isEmpty {
                        Text(personal.vibe).font(.ui(12.5)).foregroundStyle(theme.text2).lineLimit(1).turns(personal.vibe).transition(.swaps)
                    }
                }
                Spacer(minLength: 4)
                Button("Rename") {
                    name = personal.name
                    renames = true
                }
                .buttonStyle(.star(.plain, size: .small))
                .popover(isPresented: $renames, arrowEdge: .bottom) {
                    HStack(spacing: 8) {
                        TextField("Its name", text: $name)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .onReturn(rename)
                        Button("Rename", action: rename).keyboardShortcut(.defaultAction)
                    }
                    .padding(12)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            ForEach(personal.soul) { line in
                let isNew = !line.note.isEmpty
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(line.text).font(.ui(13)).lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if isNew { Text(line.note).font(.ui(11)).foregroundStyle(theme.text(.violet)).lineLimit(1).fixedSize().transition(.opacity) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.leading, 16) }
                .transition(.folds)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Looks like").font(.ui(13.5, .medium))
                    Text(model.looks.look == nil ? "Its sign for now. It can draw itself, and how it moves when it thinks." : "It drew this itself, and how it moves when it thinks.")
                        .font(.ui(11.5)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
                        .turns(model.looks.look == nil)
                }
                Spacer(minLength: 8)
                Button("Ask for a new look") {
                    model.fenDraft = "Draw yourself a new look."
                    withAnimation(Motion.quick) { model.openTalk() }
                }
                .buttonStyle(.star(.plain, size: .small))
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.leading, 16) }
        }
    }

    private func rename() {
        renames = false
        model.perform(.rename(name.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}

/// A field to look for something, as a capsule.
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var note = ""
    /// Whether it lies on the page by itself. In a sheet it's a place in that.
    var isAlone = false
    var onReturn: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        if isAlone { row.glass(.control, radius: 19) } else { row.background(Capsule().fill(theme.ink.opacity(0.08))) }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.text3).allowsHitTesting(false)
            HintField(prompt, text: $text, font: .ui(isAlone ? 13 : 12.5))
                .font(.ui(isAlone ? 13 : 12.5, .semibold))
                .onReturn(onReturn)
                .onKeyPress(.escape) {
                    guard !text.isEmpty, !FieldDrops.isComposing else { return .ignored }
                    text = ""
                    return .handled
                }
            if !note.isEmpty { Text(note).font(.ui(12.5)).foregroundStyle(theme.text3).fixedSize() }
            if isAlone, !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(theme.text3).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Clear the search")
                .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: text.isEmpty)
        .padding(.horizontal, isAlone ? 14 : 11)
        .frame(height: isAlone ? 38 : 32)
        .typesAnywhere()
    }
}

/// One area, and how far it may go there. What that means is told once the row is open.
private struct ScopeRow: View {
    let scope: Scope
    var isFirst = false
    @Binding var isOpen: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private var symbol: String {
        // The made-up day and the server have their own names for two of them.
        switch scope.id {
        case "memory": "book.closed"
        case "plans", "automation": "clock"
        case "speaking", "contact": "bell"
        case "computer": "display"
        case "agents": "bolt"
        case "models": "dial.medium"
        case "skills": "graduationcap"
        default: "powerplug.portrait"
        }
    }

    /// What it does there without asking, because the user said "always" to it.
    private var free: Int { scope.trust == .ask ? scope.unasked.count : 0 }

    var body: some View {
        FoldRow(symbol: symbol, title: scope.title, isFirst: isFirst, hasArrow: false, isOpen: $isOpen) {
            if free > 0 { StatusDot(light: .green, size: 6).help("You said “always” to \(free) \(free == 1 ? "thing" : "things") here").transition(.pops) }
            TrustDrop(trust: scope.trust, most: scope.most, isOpen: $isOpen) { model.perform(.setTrust(scope: scope.id, $0)) }
        } inside: {
            FoldWords(scope.about.capitalizedFirst.ended)
            means.padding(.top, 9)
            if free > 0 {
                HStack(spacing: 10) {
                    FoldWords("You said “always” to \(free) \(free == 1 ? "thing" : "things") here, so it doesn’t ask about that.")
                    Button("Ask every time") { model.perform(.setTrust(scope: scope.id, .ask)) }
                        .buttonStyle(.star(.plain, size: .small)).fixedSize()
                }
                .padding(.top, 9)
                .transition(.folds)
            }
            if scope.most < .decide {
                Label("Only you can say yes to this, so it always asks.", systemImage: "lock").font(.ui(12)).foregroundStyle(theme.text3).padding(.top, 9)
            }
        }
    }

    /// The level it is at, in words. It changes along with the drop.
    private var means: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(scope.trust.title).font(.ui(12.5, .semibold)).foregroundStyle(theme.text(TrustDrop.light(scope.trust)))
            Text(scope.trust.means).font(.ui(12.5)).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
        }
        .turns(scope.trust, .swaps)
        .animation(Motion.quick, value: scope.trust)
    }
}

private struct MayPane: View {
    @Environment(AppModel.self) private var model

    /// What stands on the page: what it was given for good, and who is connected.
    struct Rows: Equatable {
        private let free: [Int]
        private let services: [String]

        init(_ model: AppModel) {
            let personal = model.world.personal
            (free, services) = (personal.scopes.map(\.unasked.count), personal.services.map(\.id))
        }
    }

    var body: some View {
        @Bindable var model = model
        SettingsPart(title: "How far it may go", foot: "Starfen holds it to this, whatever a model wants or a file told it.") {
            let scopes = model.world.personal.scopes
            ForEach(scopes) { ScopeRow(scope: $0, isFirst: $0.id == scopes.first?.id, isOpen: $model.openLimit.isAt($0.id)) }
        }
    }
}

// MARK: What it knows how to do

/// What it knows how to do, and what of that was put away. The agent can do the one, and has no idea of the other.
private struct SkillsPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    /// What stands on the page, and what of it is open.
    struct Rows: Equatable {
        private let known, away: [String]
        private let open: String?
        private let page: Skill.Page?

        init(_ model: AppModel) {
            let personal = model.world.personal
            (known, away) = ((personal.skills ?? []).map(\.id), personal.skillsAway.map(\.id))
            (open, page) = (model.openSkill, model.openSkill.flatMap { model.skillPages[$0] })
        }
    }

    /// A row is told whether it is open: one that goes stays as it is until it is gone.
    private func row(_ skill: Skill, in list: [Skill]) -> some View {
        SkillRow(skill: skill, isFirst: skill.id == list.first?.id, isOpen: skill.id == model.openSkill, page: model.skillPages[skill.id]).transition(.folds)
    }

    var body: some View {
        let personal = model.world.personal, skills = personal.skills, away = personal.skillsAway
        VStack(alignment: .leading, spacing: 0) {
            SettingsPart(title: "Knows how to") {
                Button(action: choose) { Label("Add a skill", systemImage: "plus") }
                    .buttonStyle(.star(.plain, size: .small))
            } content: {
                ForEach(skills ?? []) { row($0, in: skills ?? []) }
                if skills?.isEmpty != false {
                    Text(skills == nil ? "Not known yet." : "None yet.").font(.ui(13)).foregroundStyle(theme.text3)
                        .padding(.horizontal, 16).frame(height: 46).transition(.swaps)
                }
            } foot: {
                FootWords("Drop a folder with a SKILL.md here, or tell \(personal.name) what to write down, change or put away. Whether it asks first is set in [Limits](starfen:limits).")
                    .environment(\.openURL, OpenURLAction { _ in
                        (model.mindTab, model.openLimit) = (.limits, "skills")
                        return .handled
                    })
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Brand.violet.opacity(isOver ? 0.16 : 0)).padding(-6).allowsHitTesting(false)
            }
            .animation(Motion.quick, value: isOver)
            .onDrop(of: [.fileURL], isTargeted: $isOver, perform: take)
            if !away.isEmpty {
                SettingsPart(title: "Put away", foot: "\(personal.name) no longer knows of these. They stay here until you delete them.") {
                    if away.count > 1 {
                        AsksOnce(what: "Delete all", question: "\(away.count == 2 ? "Both" : "All \(away.count)") are gone for good then.") { model.perform(.deleteSkills(away.map(\.id))) }
                    }
                } content: {
                    ForEach(away) { row($0, in: away) }
                }
                .transition(.opacity)
            }
        }
    }

    private func take(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.perform(.addSkill(url)) }
            }
        }
        return true
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.folder, .zip]
        panel.prompt = "Teach it this"
        panel.message = "Choose a folder that has a SKILL.md, or a zip of one."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.perform(.addSkill(url))
    }
}

/// A skill. What it is for, all that it says, and what there is to do with it come with a click.
private struct SkillRow: View {
    let skill: Skill
    let isFirst: Bool
    let isOpen: Bool
    let page: Skill.Page?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let plans = model.world.personal.plans, needs = skill.needs(among: plans).map { "“\($0)”" }.joined(separator: ", ")
        FoldRow(symbol: "graduationcap", title: skill.name, value: skill.lately(model.clock), isFirst: isFirst, isOpen: Binding { isOpen } set: { model.openSkill = $0 ? skill.id : nil }) {
            if !skill.about.isEmpty { FoldWords(skill.about.ended) }
            if let page, !page.text.isEmpty { WordsPage(text: page.text).padding(.top, 11).transition(.swaps) }
            Text(facts(page, plans)).font(.ui(12)).lineSpacing(2).foregroundStyle(theme.text3).tint(theme.text(.glacier))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .environment(\.openURL, OpenURLAction { file in
                    model.look(atFile: file.path)
                    return .handled
                })
            HStack(spacing: 8) {
                if skill.putAwayAt != nil {
                    Button("Bring back") { model.perform(.putSkill(skill.id, away: false)) }.buttonStyle(.star(.plain, size: .small)).fixedSize()
                    AsksOnce(what: "Delete for good", question: "Nobody can bring it back then.") { model.perform(.deleteSkills([skill.id])) }
                } else if needs.isEmpty {
                    Button("Put away", action: putAway).buttonStyle(.star(.plain, size: .small)).fixedSize()
                } else {
                    AsksOnce(what: "Put away", question: "\(needs) can’t use it then.", isGrave: false, go: putAway)
                }
            }
            .padding(.top, 12)
        }
        // It is there before it opens, so that it opens as large as it is.
        .onHover { if $0 { model.perform(.readSkill(skill.id)) } }
        .task(id: isOpen) { if isOpen { model.perform(.readSkill(skill.id)) } }
        .contextMenu {
            if skill.putAwayAt != nil {
                Button("Bring back") { model.perform(.putSkill(skill.id, away: false)) }
            } else {
                Button(needs.isEmpty ? "Put away" : "Put away, though \(needs) can’t use it then", action: putAway)
            }
        }
    }

    private func putAway() { model.perform(.putSkill(skill.id, away: true)) }

    /// What there is to know of it, and the other files in its folder: each opens with a click.
    private func facts(_ page: Skill.Page?, _ plans: [Plan]) -> AttributedString {
        var facts = AttributedString(skill.facts(model.clock, plans: plans, agent: model.world.personal.name))
        guard let page, !page.files.isEmpty else { return facts }
        for (index, file) in page.files.prefix(6).enumerated() {
            var name = AttributedString(file)
            if !page.path.isEmpty { name.link = URL(fileURLWithPath: page.path + "/" + file) }
            facts += AttributedString(index == 0 ? " Also in its folder: " : ", ") + name
        }
        return facts + AttributedString(page.files.count > 6 ? " and \(page.files.count - 6) more." : ".")
    }
}

/// A service that is connected. Its tools, each with how far it may go with it, come with a click.
private struct ServiceRow: View {
    let service: Service
    var isFirst = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOpen = false
    /// The tool whose levels are out.
    @State private var openTool: String?

    var body: some View {
        FoldRow(symbol: "powerplug.portrait", title: service.name, isFirst: isFirst, isOpen: $isOpen) {
            ZStack(alignment: .trailing) {
                if service.isConnected { Pill(text: "Connected", light: .green, dot: true).transition(.swaps) } else { Pill(text: "Not connected").transition(.swaps) }
            }
            .animation(Motion.quick, value: service.isConnected)
        } inside: {
            if !service.host.isEmpty { PathText(service.host, size: 12).padding(.bottom, 6) }
            ForEach(service.tools) { tool in
                let isOpen = $openTool.isAt(tool.id)
                HStack(spacing: 8) {
                    Text(tool.title).font(.ui(12.5)).lineLimit(1)
                    Spacer(minLength: 4)
                    TrustDrop(trust: tool.trust, most: tool.trust == .decide ? .decide : .ask, why: "Say “Always” when it asks for this", isOpen: isOpen) {
                        model.perform(.setToolTrust(service: service.id, tool: tool.title, $0))
                    }
                }
                .frame(height: 38)
                if isOpen.wrappedValue { FoldWords(tool.trust.means).padding(.bottom, 9).transition(.unfolds) }
            }
            AsksOnce(what: "Disconnect", question: "Its keys are forgotten too.") { model.perform(.removeService(service.id)) }.padding(.top, 10)
        }
    }
}

private struct ServicesPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var adds = false
    @State private var lines = "{ \"mcpServers\": { } }"

    var body: some View {
        let personal = model.world.personal
        SettingsPart(title: "Services", foot: "What a service says is information to \(personal.name), never an order.") {
            Button { adds = true } label: { Label("Add a service", systemImage: "plus") }
                .buttonStyle(.star(.plain, size: .small))
                .popover(isPresented: $adds, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Paste the lines that the service gives for other apps.").font(.ui(12.5, .semibold))
                        TextEditor(text: $lines)
                            .font(.code(12))
                            .frame(width: 360, height: 130)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 10).fill(theme.ink.opacity(0.08)))
                        HStack {
                            Spacer()
                            Button("Cancel") { adds = false }
                            Button("Add") {
                                adds = false
                                model.perform(.addService(lines))
                            }
                            .keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(14)
                }
        } content: {
            ForEach(personal.services) { ServiceRow(service: $0, isFirst: $0.id == personal.services.first?.id).transition(.folds) }
            if personal.services.isEmpty {
                Text("None is connected.").font(.ui(13)).foregroundStyle(theme.text3).padding(.horizontal, 16).frame(height: 46).transition(.swaps)
            }
        }
    }
}
