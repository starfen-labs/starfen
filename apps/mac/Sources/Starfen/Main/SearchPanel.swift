import StarfenKit
import SwiftUI

/// Looks through everything: work, files, what was said and kept, and the things the app can do.
struct SearchPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var hits: [Hit] = []
    @State private var picked = 0
    @FocusState private var isFocused: Bool

    /// One thing that was found: how it looks, and what choosing it does.
    struct Row: Identifiable {
        enum Mark { case app, symbol(String, Light), agent(String, String), orb }
        let id: String
        let mark: Mark
        let title: String
        let note: String
        var work: Work?
        let run: @MainActor () -> Void
    }

    private func rows() -> [Row] {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        let name = model.world.personal.name
        var doable: [Row] = [
            Row(id: "do-new", mark: .app, title: "New work…", note: "⌘N") { model.overlay = .newWork },
            Row(id: "do-ask", mark: .orb, title: "Ask \(name)…", note: "⌥Space") { AskPanelHost.shared.show(model: model) },
            Row(id: "do-sky", mark: .symbol("square.grid.2x2", .violet), title: "Sky: everything at once", note: "⌘0") { model.overlay = .sky },
            Row(id: "do-mac", mark: .symbol("gearshape", .glacier), title: "Settings: how it looks, agents and devices", note: "⌘,") { model.overlay = .machine },
            Row(id: "do-desk", mark: .symbol("display", .violet), title: "\(name)’s computer", note: "Place") { model.overlay = nil; model.tab = .fen; model.fenView = .computer },
            Row(id: "do-mind", mark: .symbol("brain", .violet), title: "What \(name) knows and may do", note: "Place") { model.overlay = nil; model.tab = .fen; model.fenView = .mind },
            Row(id: "do-files", mark: .symbol("square.and.arrow.up", .glacier), title: "Shared files", note: "Place") { model.overlay = nil; model.tab = .files },
        ]
        // Past the first seven, which are there before a word is written: found by what they are called.
        doable.append(Row(id: "do-plans", mark: .symbol("clock", .violet), title: "Plans: what \(name) does by itself", note: "Place") { model.overlay = nil; model.tab = .fen; model.fenView = .plans })
        for part in SettingsTab.allCases {
            doable.append(Row(id: "set-\(part.rawValue)", mark: .symbol(part.symbol, .glacier), title: "\(part.title): \(part.about)", note: "Settings") {
                model.settingsTab = part
                model.overlay = .machine
            })
        }
        doable.append(Row(id: "do-history", mark: .symbol("clock", .glacier), title: "History: what you archived, and what you did in other apps", note: "Place") {
            (model.overlay, model.tab) = (nil, .work)
            model.board.showHistory()
        })
        for agent in model.world.agents where agent.isOn {
            doable.append(Row(id: "give-\(agent.id)", mark: .agent(agent.id, agent.name), title: "Give work to \(agent.name)", note: "Action") {
                model.overlay = .newWork
                model.board.beginsWith = agent.id
            })
        }
        guard !words.isEmpty else { return Array(doable.prefix(7)) }
        let archived = Set(model.board.sorted.archived)
        var found = doable.filter { $0.title.lowercased().contains(words) }
        for work in model.world.outlines(where: { $0.title.lowercased().contains(words) || $0.folder.lowercased().contains(words) }) {
            found.append(Row(id: "work-\(work.id)", mark: .agent(work.agent, model.agentName(for: work)), title: work.title, note: "\(model.agentName(for: work)) · \(archived.contains(work.id) ? "in History" : work.state.line)", work: work) {
                model.overlay = nil
                model.open(work.id)
            })
        }
        for hit in hits where !(hit.kind == .work && found.contains { $0.id == "work-\(hit.target)" }) {
            found.append(Row(id: "hit-\(hit.id)", mark: .symbol(hit.kind.symbol, hit.kind == .file ? .glacier : .violet), title: hit.text, note: hit.note) { model.follow(hit) })
        }
        return found
    }

    var body: some View {
        let rows = rows()
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(theme.text3)
                HintField("Search, or do something", text: $query)
                    .font(.ui(18, .medium))
                    .focused($isFocused)
                    .onReturn { run(rows) }
                    .onKeyPress(.downArrow) {
                        guard !FieldDrops.isComposing else { return .ignored }
                        picked = min(rows.count - 1, picked + 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard !FieldDrops.isComposing else { return .ignored }
                        picked = max(0, picked - 1)
                        return .handled
                    }
                Kbd("esc")
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            if !rows.isEmpty {
                Rectangle().fill(theme.edge).frame(height: 1).padding(.horizontal, 6).padding(.top, 4).transition(.opacity)
                ScrollViewReader { scroll in
                    ScrollView {
                        // Hundreds may be found. All rows are of one height, so those far below needn't be there to know it.
                        LazyVStack(spacing: 2) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                Button {
                                    row.run()
                                } label: {
                                    HStack(spacing: 11) {
                                        mark(row.mark)
                                        Text(row.title).font(.ui(14, .semibold)).lineLimit(1)
                                        Spacer(minLength: 8)
                                        Text(row.note).font(.ui(12)).foregroundStyle(theme.text3).lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 44)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.ink.opacity(index == picked ? 0.13 : 0)))
                                    .animation(Motion.hover, value: index == picked)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { if $0 { picked = index } }
                                .reads(row.work, in: model)
                                .transition(.swaps)
                            }
                        }
                        .padding(.top, 6)
                    }
                    .scrollIndicators(.never)
                    .frame(height: min(44 * 7.5, CGFloat(rows.count) * 46 + 4))
                    .transition(.swaps)
                    .onChange(of: picked) { _, now in if rows.indices.contains(now) { scroll.scrollTo(rows[now].id) } }
                }
            } else if !query.isEmpty {
                Text("Nothing found for “\(query)”.").font(.ui(12.5)).foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 12)
                    .transition(.swaps)
            }
        }
        .padding(6)
        .frame(width: 560)
        .glass(.solid, radius: 22)
        .animation(Motion.quick, value: rows.map(\.id))
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 96)
        .onExitCommand { model.overlay = nil }
        .takesKeys($isFocused)
        .task(id: query) {
            picked = 0
            let words = query.trimmingCharacters(in: .whitespaces)
            guard words.count > 1 else {
                hits = []
                return
            }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let found = await model.search(words)
            // Whoever typed on meanwhile is searched for anew, and sees what was there until that is found.
            if !Task.isCancelled { hits = found }
        }
    }

    private func run(_ rows: [Row]) {
        guard rows.indices.contains(picked) else { return }
        rows[picked].run()
    }

    @ViewBuilder private func mark(_ mark: Row.Mark) -> some View {
        switch mark {
        case .app:
            if let icon = AppIcon.image {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        case .orb:
            Orb(emoji: model.world.personal.emoji, size: 28)
        case .agent(let id, let name):
            AgentIcon(agent: id, name: name, size: 28)
        case .symbol(let name, let light):
            Image(systemName: name).font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.text(light))
                .frame(width: 28, height: 28)
                .background(Circle().fill(light.color.opacity(0.18)))
        }
    }
}
