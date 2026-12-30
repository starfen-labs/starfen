import StarfenKit
import SwiftUI

/// The settings of its computer, as a sheet of glass over the page: how large it is, what of this Mac it sees, its copies,
/// and the machine itself. One of them shows at a time, and the sheet is as large for each, so nothing jumps.
struct ComputerSettings: View {
    static let size = CGSize(width: 580, height: 392)
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// The one it is about. It stays in sight while the sheet goes, also when it was deleted.
    @State private var kept: Computer?

    /// Where the sheet lies in a room. What it grows out of goes there.
    static func place(in room: CGSize) -> CGRect {
        CGRect(x: ((room.width - size.width) / 2).rounded(), y: ((room.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    var body: some View {
        ZStack {
            if let computer = model.world.computer ?? kept { sheet(computer) }
        }
        .onAppear { kept = model.world.computer }
        .onChange(of: model.world.computer == nil) { _, isGone in if isGone { model.overlay = nil } }
        // A question is about the part that it stands in, and about this time that the sheet is open.
        .onChange(of: model.computerTab) { model.computerAsk = nil }
        .onDisappear { model.computerAsk = nil }
        .onExitCommand { if model.folderAsk == nil { model.overlay = nil } }
    }

    private func sheet(_ computer: Computer) -> some View {
        let tab = Binding { model.computerTab } set: { model.computerTab = $0 }
        let told = [FenComputer.told(computer.power), computer.system].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(computer.name).font(.ui(17, .bold)).lineLimit(1).contentTransition(.opacity)
                Text(told).font(.ui(12.5)).foregroundStyle(theme.text3).lineLimit(1).contentTransition(.opacity)
            }
            .padding(.trailing, 36)
            .frame(height: 26)
            .animation(Motion.quick, value: computer.name)
            .animation(Motion.quick, value: told)
            Segments(selection: tab, options: ComputerTab.allCases.map { .init(value: $0, title: $0.title) }, height: 32)
                .fixedSize()
                .padding(.top, 12)
            ZStack(alignment: .topLeading) {
                switch model.computerTab {
                case .size: SizePane(computer: computer).transition(.swaps)
                case .folders: FoldersPane(computer: computer).transition(.swaps)
                case .copies: CopiesPane(computer: computer).transition(.swaps)
                case .system: SystemPane(computer: computer).transition(.swaps)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 16)
            .animation(Motion.fold, value: model.computerTab)
        }
        .padding(.init(top: 16, leading: 20, bottom: 18, trailing: 20))
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay(alignment: .topTrailing) { ClosesPanel().padding(16) }
        .glass(.solid, radius: 24)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings of \(computer.name)")
    }
}

extension ComputerTab {
    var title: String {
        switch self {
        case .size: "Size"
        case .folders: "Folders"
        case .copies: "Copies"
        case .system: "System"
        }
    }
}

/// One line of the settings: what it is about, and at its end what can be done about it.
private struct SetLine<Control: View>: View {
    let title: String
    var note = ""
    @ViewBuilder var control: Control
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.ui(13, .medium)).lineLimit(1)
                if !note.isEmpty { Text(note).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1) }
            }
            Spacer(minLength: 8)
            control
        }
        .frame(minHeight: 42)
    }
}

/// The line between two of them.
private struct SetRule: View {
    @Environment(\.theme) private var theme

    var body: some View { theme.edge.frame(height: 1) }
}

/// How large it is. A size that was pulled along a slider is asked for where it comes to rest.
private struct SizePane: View {
    let computer: Computer
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var draft: ComputerSize
    /// What was asked for last, so nothing is asked twice, and what it had when the sheet came.
    @State private var sent: ComputerSize
    @State private var first: ComputerSize

    init(computer: Computer) {
        self.computer = computer
        _draft = State(initialValue: computer.size)
        _sent = State(initialValue: computer.size)
        _first = State(initialValue: computer.size)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let offer = model.world.machine.offer {
                ComputerChooser(offer: offer.from(first), size: $draft, isBare: true)
            } else {
                SetLine(title: "\(computer.cpus) cores, \(computer.memoryGB) GB of memory", note: "A disk of \(computer.diskGB) GB at most") { EmptyView() }
            }
            Spacer(minLength: 12)
            FoldWords("It takes up to this much of \(model.home) while it is on. A new size counts the next time it starts, and its disk can only grow.")
        }
        .task(id: draft) {
            guard draft != sent, (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            send()
        }
        .onDisappear(perform: send)
    }

    private func send() {
        guard draft != sent, model.world.computer != nil else { return }
        sent = draft
        model.perform(.resizeComputer(draft))
    }
}

/// What of this Mac it sees.
private struct FoldersPane: View {
    let computer: Computer
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                SeenFolders(folders: computer.folders).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            FoldWords("It sees nothing else of \(model.home). What changes here counts the next time it starts.").padding(.top, 12)
        }
        .animation(Motion.fold, value: computer.folders)
    }
}

/// The folders of this Mac that it sees, and whether it can change what is there.
private struct SeenFolders: View {
    let folders: [Computer.SeenFolder]
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(folders) { folder in
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text(.glacier)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            let name = (folder.path as NSString).lastPathComponent
                            Text(name).font(.ui(13, .medium)).lineLimit(1).truncationMode(.middle)
                            if name != folder.path {
                                Text(folder.path).font(.code(11)).foregroundStyle(theme.text3).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .help(folder.path)
                        Spacer(minLength: 8)
                        PopUp(title: folder.isWritable ? "Can change" : "Can read") {
                            Picker("", selection: Binding(get: { folder.isWritable }, set: { model.perform(.seeFolder(folder.path, isWritable: $0)) })) {
                                Text("Can read").tag(false)
                                Text("Can change").tag(true)
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                            Divider()
                            Button("Stop showing it", role: .destructive) { model.perform(.unseeFolder(folder.path)) }
                        }
                        .fixedSize()
                    }
                    .frame(minHeight: 42)
                    SetRule()
                }
                .transition(.folds)
            }
            Button("Show it a folder…") {
                let message = "\(model.world.personal.name) will be able to read this folder from its computer."
                model.chooseFolder(prompt: "Let it see this", message: message) { model.perform(.seeFolder($0, isWritable: false)) }
            }
            .buttonStyle(.star(.plain, size: .small))
            .padding(.top, 10)
        }
    }
}

/// When it is copied, for how long the copies are kept, and a way back to one of them.
private struct CopiesPane: View {
    let computer: Computer
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var draft: CopyPlan
    @State private var sent: CopyPlan

    init(computer: Computer) {
        self.computer = computer
        _draft = State(initialValue: computer.copyPlan)
        _sent = State(initialValue: computer.copyPlan)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 0) {
                SetLine(title: "A copy every night", note: draft.isOn ? "At \(draft.at)" : "Off") { Toggle2(isOn: $draft.isOn) }
                SetRule()
                SetLine(title: "Kept for") {
                    PopUp(title: days(draft.days)) {
                        Picker("", selection: $draft.days) {
                            ForEach(draft.choices, id: \.self) { Text(days($0)).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    .fixedSize()
                }
                .opacity(draft.isOn ? 1 : 0.4)
                .disabled(!draft.isOn)
                SetRule()
                back
                Spacer(minLength: 12)
                FoldWords("Taken while it is off, and only if something changed. What \(model.world.personal.name) knows is copied at the same time.")
            }
            SkyClock(minute: $draft.minute)
                .opacity(draft.isOn ? 1 : 0.35)
                .allowsHitTesting(draft.isOn)
                .padding(.top, 4)
        }
        .animation(Motion.quick, value: draft.isOn)
        .animation(Motion.fold, value: model.computerAsk)
        .task(id: draft) {
            guard draft != sent, (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            send()
        }
        .onDisappear(perform: send)
    }

    @ViewBuilder private var back: some View {
        if case .back(let copy) = model.computerAsk {
            VStack(alignment: .leading, spacing: 9) {
                FoldWords("Go back to how it was \(model.clock.near(copy))? It’s turned off first. How it is now is kept too, so you can undo this.")
                HStack(spacing: 6) {
                    Button("Cancel") { model.computerAsk = nil }.buttonStyle(.star(.quiet, size: .small))
                    Button("Go back") {
                        model.computerAsk = nil
                        model.perform(.restore(copy))
                    }
                    .buttonStyle(.star(.violet, size: .small))
                }
            }
            .padding(.vertical, 10)
            .transition(.swaps)
        } else {
            SetLine(title: "Go back to a copy", note: computer.copies.last.map { "The newest is from \(model.clock.near($0))" } ?? "There is none yet") {
                if !computer.copies.isEmpty {
                    PopUp(title: "Choose…") {
                        ForEach(computer.copies.reversed(), id: \.self) { copy in
                            Button(model.clock.near(copy).capitalizedFirst) { model.computerAsk = .back(copy) }
                        }
                    }
                    .fixedSize()
                }
            }
            .transition(.swaps)
        }
    }

    private func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }

    private func send() {
        guard draft != sent, model.world.computer != nil else { return }
        sent = draft
        model.perform(.setCopyPlan(draft))
    }
}

/// What it runs, what it is called, and the way to take it away.
private struct SystemPane: View {
    let computer: Computer
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var name: String
    @FocusState private var isNamed: Bool

    init(computer: Computer) {
        self.computer = computer
        _name = State(initialValue: computer.name)
    }

    var body: some View {
        let offer = model.world.machine.offer
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "display").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.text(.violet)).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.map(\.system).flatMap { $0.isEmpty ? nil : $0 } ?? computer.system).font(.ui(13.5, .semibold)).lineLimit(1)
                    if let about = offer?.about, !about.isEmpty { Text(about).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(2) }
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.ink.opacity(0.045)))
            .accessibilityElement(children: .combine)
            .padding(.bottom, 6)
            SetLine(title: "Name") {
                HintField("Its name", text: $name)
                    .font(.ui(12.5))
                    .lineLimit(1)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .frame(width: 230)
                    .typesAnywhere()
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.well))
                    .focused($isNamed)
                    .onReturn(rename)
                    .accessibilityLabel("Its name")
            }
            SetRule()
            SetLine(title: "Turns itself off") {
                Text("After \(computer.idleMinutes) minutes with nobody there").font(.ui(12.5)).foregroundStyle(theme.text2).lineLimit(1)
            }
            SetRule()
            if model.computerAsk == .delete {
                VStack(alignment: .leading, spacing: 9) {
                    FoldWords("Delete it with all that is in it, and its copies? There is no way back. \(model.world.personal.name) can get a new one afterwards.")
                    HStack(spacing: 6) {
                        Button("Cancel") { model.computerAsk = nil }.buttonStyle(.star(.quiet, size: .small))
                        Button("Delete") {
                            model.perform(.deleteComputer)
                            model.overlay = nil
                        }
                        .buttonStyle(.star(.danger, size: .small))
                    }
                }
                .padding(.vertical, 10)
                .transition(.swaps)
            } else {
                SetLine(title: "Delete this computer") {
                    Button {
                        model.computerAsk = .delete
                    } label: {
                        Text("Delete…").foregroundStyle(theme.text(.flare))
                    }
                    .buttonStyle(.star(.quiet, size: .small))
                }
                .transition(.swaps)
            }
            Spacer(minLength: 0)
        }
        .animation(Motion.fold, value: model.computerAsk)
        .onChange(of: isNamed) { _, isNamed in if !isNamed { rename() } }
        .onDisappear(perform: rename)
    }

    /// Calls it what was typed. Without a word it keeps its name.
    private func rename() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, model.world.computer != nil else { return name = computer.name }
        if new != computer.name { model.perform(.renameComputer(new)) }
    }
}
