import StarfenKit
import SwiftUI

/// The folders of the computer that runs Starfen, to choose where work begins there.
/// The folders of this Mac say nothing about that: the agent works on the other computer.
struct FarFolderList: View {
    /// What the button that takes the folder says.
    var prompt = "Begin Here"
    var choose: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var names: [String] = []
    /// The folder that these are in.
    @State private var shown = ""
    @State private var problem: String?
    @State private var isLoading = true

    private var path: String { model.farFolder ?? "/" }

    var body: some View {
        let home = model.world.machine.home
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.farFolder = FarFolders.above(path)
                } label: {
                    Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.text2)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(theme.ink.opacity(0.08)))
                }
                .buttonStyle(PressStyle())
                .disabled(FarFolders.above(path) == nil)
                .opacity(FarFolders.above(path) == nil ? 0.4 : 1)
                .help("The folder above")
                .accessibilityLabel("The folder above")
                VStack(alignment: .leading, spacing: 1) {
                    Text("On \(model.home)").font(.ui(10.5, .medium)).foregroundStyle(theme.text3)
                    Text(Live.short(path, home: home)).font(.code(12, .medium)).foregroundStyle(theme.text(.glacier))
                        .lineLimit(1).truncationMode(.middle).contentTransition(.opacity).help(path)
                }
                Spacer(minLength: 8)
                if isLoading { ProgressView().controlSize(.small).comesLate() }
                Button("Cancel") { end() }
                    .buttonStyle(.star(.quiet, size: .small))
                    .keyboardShortcut(model.folderAsk == nil ? nil : KeyboardShortcut.cancelAction)
                Button(prompt) {
                    choose(Live.short(path, home: home))
                    end()
                }
                .buttonStyle(.star(.go, size: .small))
                // On its own card, Return takes the folder. In the composer, Return sends what was written.
                .keyboardShortcut(model.folderAsk == nil ? nil : KeyboardShortcut.defaultAction)
                .disabled(problem != nil)
                .opacity(problem != nil ? 0.4 : 1)
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(names, id: \.self) { name in
                        Button {
                            model.farFolder = FarFolders.inside(path, name)
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(theme.text(.glacier)).frame(width: 16)
                                Text(name).font(.ui(12.5)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 6)
                                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(theme.text3)
                            }
                            .padding(.horizontal, 9).frame(height: 28)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPress())
                    }
                }
                .padding(4)
            }
            // Each folder's list is one of its own: that of the last one gives way to it.
            .id(shown)
            .transition(.swaps)
            .frame(height: 154)
            .overlay {
                if let problem {
                    Text(problem).font(.ui(12)).foregroundStyle(theme.text3).multilineTextAlignment(.center).padding(.horizontal, 24)
                        .transition(.swaps)
                } else if !isLoading, names.isEmpty {
                    Text("No folders in here. Work can begin in this one.").font(.ui(12)).foregroundStyle(theme.text3)
                        .transition(.swaps)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.well))
        }
        .animation(Motion.quick, value: path)
        .animation(Motion.quick, value: shown)
        .animation(Motion.quick, value: [isLoading, problem == nil])
        .task(id: path) { await look() }
    }

    private func end() {
        model.farFolder = nil
        model.folderAsk = nil
    }

    private func look() async {
        guard let reach = model.reach else { return }
        isLoading = true
        do {
            let asked = path
            names = FarFolders.names(in: try await reach.folder("/host" + asked))
            shown = asked
            problem = nil
        } catch {
            guard !Task.isCancelled else { return }
            names = []
            // The server speaks of a file. Here it is a folder that isn't there.
            if case WireError.refused(status: 404, _, _) = error {
                problem = "That folder isn’t there. Go up, and choose another."
            } else {
                problem = LiveSource.words(for: error, isLocal: false)
            }
        }
        isLoading = false
    }
}

/// A row that lights up while it is pressed.
private struct RowPress: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.ink.opacity(configuration.isPressed ? 0.12 : 0)))
    }
}

/// The same list as a card of its own over the window, where a folder is asked for outside of new work.
struct FolderAskCard: View {
    let ask: AppModel.FolderAsk
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Scrim(color: NSColor(theme.base).withAlphaComponent(0.55)) {
                model.farFolder = nil
                model.folderAsk = nil
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(ask.message).font(.ui(14, .semibold)).foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                FarFolderList(prompt: ask.prompt, choose: ask.use)
            }
            .padding(.init(top: 16, leading: 16, bottom: 14, trailing: 16))
            .frame(width: 560)
            .glass(.solid, radius: 26)
        }
    }
}
