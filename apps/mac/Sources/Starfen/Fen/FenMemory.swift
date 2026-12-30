import AppKit
import StarfenKit
import SwiftUI

/// Its memory: a search over all of it, what it knows line by line, and under that how it is kept. The lines have the page.
/// All that is only set now and then waits in rows that are closed.
struct MemoryPage: View {
    @Environment(AppModel.self) private var model

    /// What stands on the page.
    struct Rows: Equatable {
        private let word: String
        private let memory: Remembering?
        private let lines, topics, files: [String]

        init(_ model: AppModel) {
            let personal = model.world.personal
            word = model.pastQuery.trimmingCharacters(in: .whitespaces)
            (memory, lines, topics, files) = (personal.memory, personal.known.map(\.id), personal.topics.map(\.id), personal.files.map(\.id))
        }
    }

    var body: some View {
        let personal = model.world.personal
        let word = model.pastQuery.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 0) {
            Lookup().padding(.bottom, 24)
            if word.isEmpty {
                if let sources = personal.memory?.sources { TakesOver(sources: sources).transition(.swaps) }
                KnownPart(title: "About you", facts: personal.facts, empty: "Nothing yet. Tell it one thing about you, and it keeps it here.", asksAgents: true)
                if personal.keepsTopics { TopicsPart(topics: personal.topics, empty: empty(personal)).transition(.swaps) }
                if !personal.keepsTopics || !personal.rest.isEmpty {
                    KnownPart(title: "What else matters", facts: personal.rest, empty: empty(personal)).transition(.swaps)
                }
                KeptPart()
            } else {
                FoundPart(word: word).transition(.swaps)
            }
        }
    }

    private func empty(_ personal: PersonalAgent) -> String {
        personal.memory?.sources == nil ? "What it learns along the way lands here." : "It’s still going through what it knew before."
    }
}

private extension PersonalAgent {
    /// Whether it writes down what matters by topic. What an earlier way left may be there as lines too.
    var keepsTopics: Bool { !topics.isEmpty || memory?.way == "topics" }
}

// MARK: Looking something up

/// The one place to look something up in: what it knows, and all that was ever said.
private struct Lookup: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        SearchField(text: $model.pastQuery, prompt: "Search what it knows, and all that was ever said", isAlone: true) { look(for: model.pastQuery) }
            .onChange(of: model.pastQuery) {
                let query = model.pastQuery
                Task {
                    try? await Task.sleep(for: .milliseconds(100))
                    if query == model.pastQuery { look(for: query) }
                }
            }
    }

    private func look(for query: String) {
        Task {
            let hits = await model.search(query)
            if query == model.pastQuery { withAnimation(Motion.fold) { model.pastHits = hits } }
        }
    }
}

/// What was found: the lines that it knows, and then what was said, each of which leads to its place in the talk.
private struct FoundPart: View {
    let word: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let lines = model.world.personal.known.filter { $0.text.localizedCaseInsensitiveContains(word) }
        let hits = model.pastHits.filter { $0.kind != .memory }.prefix(30)
        if !lines.isEmpty {
            SettingsPart(title: "What it knows") {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, fact in FactRow(fact: fact, isFirst: index == 0, word: word).transition(.folds) }
            }
            .transition(.swaps)
        }
        if !hits.isEmpty {
            SettingsPart(title: "What was said") {
                ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in SaidRow(hit: hit, isFirst: index == 0, word: word).transition(.folds) }
            }
            .transition(.swaps)
        }
        if lines.isEmpty, hits.isEmpty {
            Text("Nothing with “\(word)”.").font(.ui(13)).foregroundStyle(theme.text2)
                .frame(maxWidth: .infinity).padding(.top, 40)
                .transition(.swaps)
        }
    }
}

private struct SaidRow: View {
    let hit: Hit
    let isFirst: Bool
    let word: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button { model.follow(hit) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                Image(systemName: hit.kind.symbol).font(.system(size: 12)).foregroundStyle(theme.text3).frame(width: RowLine.mark)
                Text(marked(hit.text, word, theme: theme)).font(.ui(13)).lineSpacing(2).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(hit.note).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, RowLine.edge)
            .padding(.vertical, 12)
            .background { RowHover(isOver: isOver) }
            .contentShape(Rectangle())
        }
        .buttonStyle(OpensStyle())
        .hovers($isOver)
        .overlay(alignment: .top) { if !isFirst { RowLine() } }
        .help("Go to where it was said")
    }
}

// MARK: What it knows

/// A few lines that it knows, with room between them, and the others once they are asked for.
private struct KnownPart: View {
    let title: String
    let facts: [Fact]
    let empty: String
    /// Whether it ends with the way to what the user's other agents know about them.
    var asksAgents = false
    @State private var isWhole = false
    private static let most = 6

    var body: some View {
        let isCut = !isWhole && facts.count > Self.most + 1
        SettingsPart(title: title) {
            ForEach(Array((isCut ? Array(facts.prefix(Self.most)) : facts).enumerated()), id: \.element.id) { index, fact in
                FactRow(fact: fact, isFirst: index == 0).transition(.folds)
            }
            if isCut { MoreRow(title: "Show all \(facts.count)") { isWhole = true } }
            if facts.isEmpty { EmptyRow(text: empty).transition(.swaps) }
            if asksAgents { AgentsRow() }
        }
    }
}

/// What it wrote down by topic. Each opens to its lines.
private struct TopicsPart: View {
    let topics: [Topic]
    let empty: String
    @State private var open: String?
    @State private var isWhole = false
    private static let most = 8

    var body: some View {
        let isCut = !isWhole && topics.count > Self.most + 1
        let shown = isCut ? Array(topics.prefix(Self.most)) : topics
        SettingsPart(title: "Topics") {
            ForEach(shown) { topic in
                FoldRow(
                    symbol: "doc.text", title: topic.title, value: "\(topic.facts.count) line\(topic.facts.count == 1 ? "" : "s")",
                    isFirst: topic.id == shown.first?.id, isOpen: $open.isAt(topic.id)
                ) {
                    VStack(alignment: .leading, spacing: 0) { ForEach(topic.facts) { FactRow(fact: $0, isFirst: true, isInside: true) } }
                        .padding(.horizontal, -FactRow.reach)
                }
                .transition(.folds)
            }
            if isCut { MoreRow(title: "Show all \(topics.count)") { isWhole = true } }
            if topics.isEmpty { EmptyRow(text: empty).transition(.swaps) }
        }
    }
}

/// The last row of what it knows about the user: the way to what their other agents know of them, under their marks.
private struct AgentsRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button { model.arrive(at: .sources, isAgain: true) } label: {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(model.world.agents.prefix(4)) { AgentIcon(agent: $0.id, name: $0.name, size: 16, isBare: true) }
                }
                Text("Read from your agents").font(.ui(13)).foregroundStyle(isOver ? theme.text : theme.text2)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.text3)
                    .offset(x: isOver ? 3 : 0)
            }
            .padding(.horizontal, RowLine.edge)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
            .background { RowHover(isOver: isOver) }
            .contentShape(Rectangle())
        }
        .buttonStyle(OpensStyle())
        .hovers($isOver)
        .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.leading, RowLine.edge) }
        .help("Reads what your other agents know about you. You see what is new before it is kept.")
    }
}

/// The last row of a sheet that doesn't show everything yet.
private struct MoreRow: View {
    let title: String
    let open: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button { withAnimation(Motion.fold) { open() } } label: {
            Text(title).font(.ui(13)).foregroundStyle(theme.text2)
                .padding(.horizontal, RowLine.edge)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .background { RowHover(isOver: isOver) }
                .contentShape(Rectangle())
        }
        .buttonStyle(OpensStyle())
        .hovers($isOver)
        .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.leading, RowLine.edge) }
    }
}

private struct EmptyRow: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text).font(.ui(13)).lineSpacing(2).foregroundStyle(theme.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, RowLine.edge)
            .padding(.vertical, 14)
    }
}

/// What lights up under the pointer in a row of a sheet.
private struct RowHover: View {
    let isOver: Bool
    @Environment(\.theme) private var theme

    var body: some View { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.ink.opacity(isOver ? 0.05 : 0)).padding(4) }
}

/// One line it knows, and whole with a click if it's a long one. The user can change it, or have it forgotten.
private struct FactRow: View {
    let fact: Fact
    var isFirst = false
    /// The word that was looked for, to mark.
    var word = ""
    /// Whether it's in a row that is open: then it is closer to the next one.
    var isInside = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isHovered = false
    @State private var isOpen = false
    @State private var draft: String?
    @FocusState private var isFocused: Bool
    /// How much of the line's end is under "Edit" and "Forget", and how far its light reaches out inside another row.
    private static let tags: CGFloat = 112
    static let reach: CGFloat = 10

    private var words: Text {
        guard let change = fact.change else { return word.isEmpty ? Text(fact.text) : Text(marked(fact.text, word, theme: theme)) }
        return Text("\(Text(change.before))\(Text(change.old).strikethrough().foregroundStyle(theme.text3))\(Text(" " + change.new + change.after))")
    }

    var body: some View {
        let hasTags = isHovered && draft == nil
        Group {
            if let text = draft {
                HintField("", text: Binding(get: { text }, set: { draft = $0 }), axis: .vertical)
                    .font(.ui(13))
                    .takesKeys($isFocused)
                    .onReturn(save)
                    .onExitCommand { draft = nil }
            } else {
                Button {
                    withAnimation(Motion.fold) { isOpen.toggle() }
                } label: {
                    OpeningText(words, size: 13, color: isInside ? theme.text2 : theme.text, lines: 2, isOpen: isOpen)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OpensStyle())
                // The tags lie over the end of the line, so nothing moves when the pointer comes by.
                .mask {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: hasTags ? 18 : 0)
                        Color.clear.frame(width: hasTags ? Self.tags : 0)
                    }
                    .animation(Motion.hover, value: hasTags)
                }
            }
        }
        .padding(.horizontal, isInside ? Self.reach : RowLine.edge)
        .padding(.vertical, isInside ? 5 : 11)
        .frame(maxWidth: .infinity, minHeight: isInside ? 28 : 42, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: isInside ? 9 : 11, style: .continuous)
                .fill(fact.change != nil ? Brand.violet.opacity(0.14) : theme.ink.opacity(isHovered || draft != nil ? 0.05 : 0))
                .padding(isInside ? 0 : 4)
        }
        .overlay(alignment: .topTrailing) {
            if hasTags {
                HStack(spacing: 4) {
                    Button("Edit") { draft = fact.text }.foregroundStyle(theme.text2)
                    Button("Forget") { model.perform(.forget(fact: fact.id)) }.foregroundStyle(theme.text(.flare))
                }
                .buttonStyle(SmallTagStyle())
                .padding(.trailing, isInside ? 6 : RowLine.edge)
                .frame(height: isInside ? 28 : 42)
                .transition(.opacity.animation(Motion.hover))
            }
        }
        .overlay(alignment: .top) { if !isFirst { theme.edge.frame(height: 1).padding(.leading, RowLine.edge) } }
        .contentShape(Rectangle())
        .comesIntoSight(isOpen)
        .hovers($isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Edit") { draft = fact.text }
        .accessibilityAction(named: "Forget") { model.perform(.forget(fact: fact.id)) }
    }

    private func save() {
        guard let text = draft?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        draft = nil
        if !text.isEmpty, text != fact.text { model.perform(.editFact(id: fact.id, text: text)) }
    }
}

/// A word to press, small, on a line.
private struct SmallTagStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(11, .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(theme.ink.opacity(configuration.isPressed ? 0.2 : 0.09)))
    }
}

/// A line that a search found, with the word that was looked for marked.
func marked(_ text: String, _ query: String, theme: Theme) -> AttributedString {
    var string = AttributedString(text)
    let word = query.trimmingCharacters(in: .whitespaces)
    guard !word.isEmpty else { return string }
    var from = string.startIndex
    while let range = string[from...].range(of: word, options: .caseInsensitive), !range.isEmpty {
        string[range].backgroundColor = Brand.glacier.opacity(0.35)
        from = range.upperBound
    }
    return string
}

extension Hit.Kind {
    var symbol: String {
        switch self {
        case .said: "bubble.left"
        case .memory: "book.closed"
        case .work: "bolt"
        case .file: "doc"
        }
    }
}

// MARK: How it is kept

/// It is on its way from one way to remember to another, so what is here isn't all of it yet.
private struct TakesOver: View {
    let sources: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            LiveThought(size: 16)
            Text("It’s taking over what it knows from \(sources)").font(.ui(13)).lineLimit(1)
            Spacer(minLength: 12)
            Button("See it in Plans") { withAnimation(Motion.quick) { model.fenView = .plans } }
                .buttonStyle(.star(.quiet, size: .small))
        }
        .padding(.horizontal, RowLine.edge)
        .frame(height: 46)
        .glass(.sheet, radius: 16)
        .padding(.bottom, 24)
    }
}

/// How it remembers, the conversation, and the files that all of it is in. Hardly anybody needs these often.
private struct KeptPart: View {
    @Environment(AppModel.self) private var model
    @State private var open: String?

    var body: some View {
        let personal = model.world.personal
        let files = personal.files.count
        SettingsPart(title: "How it’s kept") {
            if let memory = personal.memory {
                FoldRow(symbol: "brain", title: "How it remembers", value: memory.present?.name ?? "", isFirst: true, isOpen: $open.isAt("ways")) {
                    WaysInside(memory: memory)
                }
            }
            FoldRow(symbol: "bubble.left.and.bubble.right", title: "The conversation", isFirst: personal.memory == nil, isOpen: $open.isAt("talk")) {
                TalkInside()
            }
            FoldRow(symbol: "folder", title: "Its files", value: files == 0 ? "" : "\(files)", isOpen: $open.isAt("files")) {
                FilesInside()
            }
        }
    }
}

/// The ways to remember, and the one that is in use. Another one is a click away, and a yes: it has to take over what it knows.
private struct WaysInside: View {
    let memory: Remembering
    @Environment(AppModel.self) private var model
    /// The way that was clicked last. While it isn't the one in use, the user is asked about it.
    @State private var asked: String?

    var body: some View {
        let personal = model.world.personal
        VStack(alignment: .leading, spacing: 14) {
            WayCards(ways: memory.ways, picked: asked ?? memory.way) { way in
                guard personal.hasMemory, way != memory.way else {
                    withAnimation(Motion.fold) { asked = nil }
                    return model.perform(.remember(way: way))
                }
                withAnimation(Motion.fold) { asked = way }
            }
            if asked != memory.way, let way = memory.ways.first(where: { $0.id == asked }) {
                VStack(alignment: .leading, spacing: 10) {
                    FoldWords(Text("What’s new goes into **\(way.name)** then. \(personal.name) takes over by itself what it knows from **\(memory.present?.name ?? "")**, and the old files stay."))
                    HStack(spacing: 6) {
                        Button("Cancel") { withAnimation(Motion.fold) { asked = nil } }.buttonStyle(.star(.quiet, size: .small))
                        Button("Switch") { model.perform(.remember(way: way.id)) }.buttonStyle(.star(.violet, size: .small))
                    }
                }
                .transition(.unfolds)
            } else {
                FoldWords("What is lit is always in its mind. The rest it looks up when it needs it.").transition(.unfolds)
            }
        }
    }
}

private struct TalkInside: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FoldWords("There is one, and it never ends. When it gets long, the old part is summed up, and every word can still be found.")
            HStack(spacing: 6) {
                Button("Sum it up now") { model.perform(.compact) }.buttonStyle(.star(.plain, size: .small))
                AsksOnce(what: "Begin again", question: "What it knows about you stays.") { model.perform(.clear) }
            }
        }
    }
}

/// The files that all of it is in. A click looks at one, or opens the folder.
private struct FilesInside: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let personal = model.world.personal
        VStack(alignment: .leading, spacing: 0) {
            ForEach(personal.files) { file in
                OwnFileRow(file: file, among: personal.files.filter { !$0.isFolder }.compactMap(\.path))
            }
            FoldWords("You can change them yourself." + (personal.copies == 0 ? "" : " A copy of all this is kept for each of the last \(personal.copies == 1 ? "day" : "\(personal.copies) days")."))
                .padding(.top, 10)
            Button("Show in Finder") {
                guard let folder = personal.folder else { return }
                NSWorkspace.shared.open(URL(fileURLWithPath: (folder as NSString).expandingTildeInPath))
            }
            .buttonStyle(.star(.plain, size: .small))
            .disabled(personal.folder == nil)
            .help(personal.folder != nil ? "Open the folder that holds them" : model.isMadeUp ? "The made-up morning has no files" : "They are on \(model.home), where Starfen runs")
            .padding(.top, 12)
        }
    }
}

private struct OwnFileRow: View {
    let file: OwnFile
    let among: [String]
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        LookButton(help: file.isFolder ? "Open this folder in Files" : "Look at it") { place in
            guard let path = file.path else { return }
            if file.isFolder { model.show(folder: path) } else { model.look(atFile: path, among: among, place: place) }
        } label: {
            HStack(spacing: 8) {
                PathText(file.name, size: 12).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(file.note).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
            }
            .padding(.horizontal, FactRow.reach)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(isOver && file.path != nil ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .disabled(file.path == nil)
        .padding(.horizontal, -FactRow.reach)
        .hovers($isOver)
    }
}

// MARK: The ways to remember

/// The ways to remember beside each other, each with a small picture of how it works.
struct WayCards: View {
    let ways: [Remembering.Way]
    let picked: String?
    let pick: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(ways) { way in
                WayCard(way: way, isOn: way.id == picked) { pick(way.id) }
            }
        }
        // All of them are as high as the one that says the most.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Someone new asks how to remember, at the end of the talk. Whoever just begins to talk finds the same in its mind later.
struct AsksHowToRemember: View {
    let memory: Remembering
    let emoji: String
    @Environment(AppModel.self) private var model
    @State private var picked: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatRow(place: Talk.Place(isFirst: true, isLast: false)) {
                EmptyView()
            } content: {
                ChatBubble(place: Talk.Place(isLast: false)) {
                    MarkText(text: "How should I remember what you tell me? You can change that any time, under **Mind**.")
                }
                .leavesTheCard()
            }
            ChatRow(place: Talk.Place(isFirst: false, isLast: true)) {
                Orb(emoji: emoji, size: 28)
            } content: {
                WayCards(ways: memory.ways, picked: picked) { way in
                    guard picked == nil else { return }
                    withAnimation(Motion.spring) { picked = way }
                    // The user sees what they chose before the question goes.
                    Task {
                        try? await Task.sleep(for: .milliseconds(800))
                        model.perform(.remember(way: way))
                    }
                }
                .padding(10)
                .talkCard(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }
}

private struct WayCard: View {
    let way: Remembering.Way
    let isOn: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                WayPicture(way: way.id, isLit: isOn || isOver)
                    .frame(height: 86)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 6) {
                    ZStack {
                        Image(systemName: "circle").foregroundStyle(theme.text3).opacity(isOn ? 0 : 1)
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.text(.violet)).scaleEffect(isOn ? 1 : 0.6).opacity(isOn ? 1 : 0)
                    }
                    .font(.system(size: 13, weight: .medium))
                    Text(way.name).font(.ui(13, .semibold)).foregroundStyle(isOn ? theme.text : theme.text2).lineLimit(1)
                }
                .padding(.top, 10)
                Text(way.about)
                    .font(.ui(11.5)).lineSpacing(2).foregroundStyle(theme.text3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                Spacer(minLength: 0)
            }
            .padding(8)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Lozenge(isOn: isOn, isOver: isOver, radius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .onHover { over in withAnimation(Motion.spring) { isOver = over } }
        .accessibilityLabel("\(way.name). \(way.about)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How a way works, as a few small pages. What is lit there is always in the agent's mind.
private struct WayPicture: View {
    let way: String
    /// Whether it's in use, or looked at: then its pages stand up.
    let isLit: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            LinearGradient(colors: [Brand.violet.opacity(0.2), Brand.glacier.opacity(0.13)], startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { room in
                Group {
                    switch way {
                    case "timeline": timeline
                    case "topics": topics
                    default: direct
                    }
                }
                .scaleEffect(min(1, room.size.width / 164))
                .position(x: room.size.width / 2, y: room.size.height / 2)
            }
        }
        .accessibilityHidden(true)
    }

    /// A page for each day, and one with what will matter later. The last two days are in its mind too.
    private var timeline: some View {
        HStack(alignment: .bottom, spacing: 12) {
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<4, id: \.self) { day in
                    VStack(spacing: 5) {
                        SmallPage(width: 17, height: 25, lines: [0.9, 0.6, day % 2 == 0 ? 0.8 : 0.4], lit: day > 1 ? 0..<3 : 0..<0)
                            .offset(y: isLit ? 0 : 5)
                            .animation(Motion.spring.delay(isLit ? Double(day) * 0.035 : 0), value: isLit)
                        Circle().fill(day > 1 ? Brand.violet : theme.ink.opacity(0.28)).frame(width: 4, height: 4)
                    }
                }
            }
            .background(alignment: .bottom) { theme.ink.opacity(0.16).frame(height: 1).padding(.bottom, 1.5).padding(.horizontal, -5) }
            SmallPage(width: 37, height: 50, lines: [0.6, 0.95, 0.8, 0.95, 0.5], lit: 0..<5)
                .offset(y: isLit ? 0 : 5)
                .animation(Motion.spring.delay(isLit ? 0.17 : 0), value: isLit)
        }
    }

    /// It knows the titles, and opens the one that it needs.
    private var topics: some View {
        ZStack {
            ForEach([0, 2, 1], id: \.self) { place in
                let isOpen = place == 1, side = CGFloat(place - 1)
                SmallPage(width: 41, height: 52, lines: [0.75, 0.95, 0.7, 0.9, 0.55], lit: isOpen && isLit ? 0..<5 : 0..<1)
                    .rotationEffect(.degrees(isLit ? side * 8 : side * 3), anchor: .bottom)
                    .offset(x: side * (isLit ? 40 : 30), y: isOpen ? (isLit ? -5 : 2) : 4)
            }
        }
        .animation(Motion.spring, value: isLit)
    }

    /// One page, and all of it is in its mind.
    private var direct: some View {
        SmallPage(width: 58, height: 60, lines: [0.55, 0.95, 0.8, 0.95, 0.7, 0.4], lit: 0..<6)
            .scaleEffect(isLit ? 1.06 : 0.96)
            .animation(Motion.spring, value: isLit)
    }
}

/// A page with a few lines, as long as parts of its width. Some of them are lit.
private struct SmallPage: View {
    let width: CGFloat
    let height: CGFloat
    let lines: [CGFloat]
    let lit: Range<Int>
    @Environment(\.theme) private var theme

    var body: some View {
        let edge = width * 0.17, isNight = theme.sky == .night
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                Capsule().fill(lit.contains(index) ? Brand.violet : theme.ink.opacity(isNight ? 0.3 : 0.2))
                    .frame(width: (width - edge * 2) * lines[index], height: max(2, width * 0.065))
                if index < lines.count - 1 { Spacer(minLength: 0) }
            }
        }
        .padding(.vertical, height * 0.17)
        .padding(.horizontal, edge)
        .frame(width: width, height: height, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: width * 0.13, style: .continuous)
                .fill(isNight ? Color(red: 0.24, green: 0.23, blue: 0.4) : .white)
                .shadow(color: .black.opacity(isNight ? 0.35 : 0.12), radius: 3, y: 1.5)
        }
    }
}
