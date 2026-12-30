import StarfenKit
import SwiftUI

/// What isn't in the list: what the user archived, and what they did with their agents in other apps. Each of them goes on
/// where it was once it is opened. What is Starfen's can be deleted for good.
struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.pagePlace) private var place
    @State private var words = ""
    @State private var last = Last<[PastWork]>()
    /// The one that the arrow keys went to.
    @State private var picked: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        let words = words.trimmingCharacters(in: .whitespaces)
        let all = last.read(in: place) { model.world.history(model.board.sorted.archived, words: words) }
        VStack(spacing: 0) {
            head(all, isSearch: !words.isEmpty)
            ZStack(alignment: .top) {
                if all.isEmpty {
                    Text(words.isEmpty ? "Nothing here. What you archive comes here." : "Nothing with these words.")
                        .font(.ui(13.5)).foregroundStyle(theme.text3).turns(words.isEmpty).padding(.top, 70).transition(.swaps)
                }
                ScrollViewReader { scroll in
                    ScrollView { PastRows(all: all, picked: picked).equatable() }
                        .scrollIndicators(.never)
                        .onChange(of: picked) { if let picked { scroll.scrollTo(picked) } }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .animation(Motion.quick, value: all.isEmpty)
        }
        .frame(maxWidth: 1180, maxHeight: .infinity, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .glass(.sheet, radius: 20)
        .padding(.init(top: 4, leading: 14, bottom: 14, trailing: 14))
        .frame(maxWidth: .infinity)
        .onExitCommand { model.board.showHistory(false) }
        .onKeyPress(keys: [.downArrow, .upArrow]) { press in
            guard !FieldDrops.isComposing, !all.isEmpty else { return .ignored }
            let at = all.firstIndex { $0.id == picked }, down = press.key == .downArrow
            picked = all[at.map { min(all.count - 1, max(0, $0 + (down ? 1 : -1))) } ?? 0].id
            return .handled
        }
        .onChange(of: words) { picked = nil }
        .onChange(of: model.board.showsHistory, initial: true) {
            guard model.board.showsHistory else { return }
            picked = nil
            Task { await $isFocused.take() }
        }
    }

    private func head(_ all: [PastWork], isSearch: Bool) -> some View {
        let ours = all.filter(\.isOurs).map(\.id)
        return HStack(spacing: 12) {
            Text("History").font(.ui(20, .bold)).tracking(-0.3).foregroundStyle(theme.text)
            Spacer(minLength: 8)
            SearchField(text: $words, prompt: "Search") {
                if let one = all.first(where: { $0.id == picked }) ?? (isSearch ? all.first : nil) { one.open(in: model) }
            }
            .focused($isFocused)
            .frame(width: 210)
            Button { model.board.delete(ours) } label: {
                // The box stays where it is when the first letter is in it.
                ZStack(alignment: .trailing) {
                    Text("Delete these…").hidden()
                    Text(isSearch ? "Delete these…" : "Delete all…").turns(isSearch)
                }
                .foregroundStyle(theme.text(.flare))
            }
            .buttonStyle(.star(.quiet, size: .regular))
            .fixedSize()
            .disabled(ours.isEmpty)
            .opacity(ours.isEmpty ? 0.35 : 1)
        }
        .animation(Motion.quick, value: isSearch)
        .animation(Motion.quick, value: ours.isEmpty)
        .padding(.init(top: 16, leading: 24, bottom: 10, trailing: 12))
    }
}

extension PastWork {
    @MainActor fileprivate func open(in model: AppModel) {
        switch self {
        case .work(let work): model.open(work.id)
        case .session(let session): model.perform(.pickUp(session))
        }
    }
}

private struct PastRows: View, Equatable {
    let all: [PastWork]
    let picked: String?

    var body: some View {
        LazyVStack(spacing: 2) {
            ForEach(all) { PastRow(past: $0, isPicked: $0.id == picked).transition(.folds) }
        }
        .animation(Motion.fold, value: all.map(\.id))
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
    }
}

/// One of them: who, what, when, and where that was. A click anywhere on it opens it.
private struct PastRow: View {
    let past: PastWork
    let isPicked: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        ZStack(alignment: .trailing) {
            Button { past.open(in: model) } label: { line }
                .buttonStyle(PressStyle(scale: 0.99))
                .accessibilityLabel("Open \(past.title)")
            if past.isOurs { Bin { model.board.delete([past.id]) }.padding(.trailing, 8) }
        }
        .hovers($isOver)
        .contextMenu {
            Button("Open") { past.open(in: model) }
            if past.isOurs {
                Divider()
                Button("Delete…", role: .destructive) { model.board.delete([past.id]) }
            }
        }
    }

    private var line: some View {
        HStack(spacing: 12) {
            AgentIcon(agent: past.agent, name: model.world.agent(past.agent)?.name ?? "", size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(past.title).font(.ui(13, .medium)).foregroundStyle(theme.text).lineLimit(1).help(past.title)
                about.font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if past.folder.isEmpty {
                Text(WorkFolders.temporary).font(.ui(12)).foregroundStyle(theme.text3).fixedSize()
            } else {
                PathText(past.folder.briefPath(30)).fixedSize().help(past.folder)
            }
            Text("Open").font(.ui(12.5, .semibold)).foregroundStyle(theme.text(.violet))
                .padding(.horizontal, 14).frame(height: 28)
                .background(Capsule().fill(Brand.violet.opacity(isOver || isPicked ? 0.26 : 0.13)))
        }
        .padding(.leading, 12)
        // The button that deletes it lies at the end, and has its room where there is none.
        .padding(.trailing, 44)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOver || isPicked ? theme.hovered : .clear))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var about: some View {
        switch past {
        case .work(let work):
            Text(work.wentWrong || !work.state.isDone ? work.state.line : "Done \(model.clock.ago(past.at))")
        case .session(let session):
            HStack(spacing: 5) {
                Image(systemName: "apple.terminal").font(.system(size: 9.5, weight: .medium))
                Text("In another app, \(model.clock.ago(session.at))")
            }
        }
    }
}

private struct Bin: View {
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash").font(.system(size: 12.5, weight: .medium)).foregroundStyle(isOver ? theme.text(.flare) : theme.text3)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Brand.flare.opacity(isOver ? 0.16 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .hovers($isOver)
        .help("Delete it for good")
        .accessibilityLabel("Delete")
    }
}
