import StarfenKit
import SwiftUI

/// How a piece of work goes on: with which model, how hard it thinks, and how far it may go.
struct SessionPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var refused = false

    var body: some View {
        if let work = model.currentWork {
            let agent = model.world.agent(work.agent)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    AgentIcon(agent: work.agent, name: model.agentName(for: work), size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(work.title).font(.ui(13.5, .semibold)).lineLimit(1)
                        Text("How this one goes on").font(.ui(11)).foregroundStyle(theme.text3)
                    }
                    Spacer(minLength: 4)
                    Button {
                        model.overlay = nil
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.text2)
                            .frame(width: 26, height: 26)
                            .glass(.control, radius: 13, shadow: false)
                    }
                    .buttonStyle(PressStyle())
                    .keyboardShortcut(model.closesPanel)
                    .accessibilityLabel("Close")
                }
                .padding(.bottom, 12)
                GroupLabel("Model")
                Menu {
                    ForEach(models(agent, work), id: \.self) { name in
                        Button(name) { model.perform(.setModel(work: work.id, name)) }
                    }
                } label: {
                    HStack(spacing: 9) {
                        Text(work.model.isEmpty ? "The agent’s own choice" : work.model).font(.ui(13, .semibold)).foregroundStyle(theme.text).lineLimit(1)
                            .turns(work.model)
                            .animation(Motion.quick, value: work.model)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.text3)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.ink.opacity(0.07)))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .padding(.top, 6)
                EffortSlider(levels: EffortLevel.all, level: work.effort.rawValue, isNarrow: true) { id in
                    if let effort = Effort(rawValue: id) { model.perform(.setEffort(work: work.id, effort)) }
                } title: {
                    GroupLabel("How hard it thinks")
                }
                .padding(.horizontal, -6)
                .padding(.top, 7)
                .zIndex(1)
                GroupLabel("How far it may go").padding(.top, 10)
                VStack(spacing: 2) {
                    ForEach(model.world.agent(work.agent)?.modes ?? Permissions.common, id: \.self) { permissions in
                        let isOn = work.permissions == permissions
                        Button {
                            choose(permissions, for: work)
                        } label: {
                            HStack(spacing: 9) {
                                Circle().strokeBorder(isOn ? Brand.green : theme.ink.opacity(0.35), lineWidth: isOn ? 4.5 : 1.5).frame(width: 14, height: 14)
                                Text(permissions.title).font(.ui(12.5, isOn ? .semibold : .regular)).foregroundStyle(isOn ? theme.text : theme.text2)
                                    .turns(isOn)
                                Spacer(minLength: 4)
                                if permissions == .fullAccess {
                                    Image(systemName: "touchid").font(.system(size: 12)).foregroundStyle(theme.text3)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.ink.opacity(isOn ? 0.08 : 0)))
                            .animation(Motion.quick, value: isOn)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(.top, 5)
                if refused {
                    Text("That was not you, so it stays as it was.").font(.ui(11.5)).foregroundStyle(theme.text(.flare)).padding(.top, 6).padding(.horizontal, 2)
                        .transition(.swaps)
                } else if work.waitsForTurn {
                    Text(Permissions.fromNextTurn).font(.ui(11.5)).foregroundStyle(theme.text3).padding(.top, 6).padding(.horizontal, 2)
                        .transition(.swaps)
                }
                HStack(spacing: 6) {
                    GroupLabel("Works in")
                    Spacer(minLength: 4)
                    Button {
                        addFolder(to: work)
                    } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.text3)
                            .frame(width: 26, height: 22)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(0.06)))
                    }
                    .buttonStyle(PressStyle())
                    .help("Let it use one more folder")
                    .accessibilityLabel("Add a folder")
                }
                .padding(.top, 10)
                Flow(spacing: 6, lineSpacing: 6) {
                    FolderTab(text: work.folder, isOn: true)
                    ForEach(work.moreFolders, id: \.self) { folder in
                        FolderTab(text: folder, isOn: false) { model.perform(.removeFolder(work: work.id, folder)) }.transition(.opacity)
                    }
                }
                .padding(.top, 3)
                .animation(Motion.fold, value: work.moreFolders)
                if work.context != nil {
                    // How full its mind is.
                    Meters(work: work).padding(.top, 14)
                }
                usage(of: work, agent).padding(.top, 12)
            }
            .padding(14)
            .animation(Motion.fold, value: [refused, work.waitsForTurn])
            .frame(width: 320)
            .glass(.solid, radius: 22)
            .glowsAtTheEnd(radius: 22)
            .onExitCommand { if model.folderAsk == nil { model.overlay = nil } }
        }
    }

    /// What is left of the plan in a line, which leads to the whole of it.
    private func usage(of work: Work, _ agent: WorkingAgent?) -> some View {
        let limits = agent?.usage.glance(at: model.world.now) ?? []
        return Button {
            model.showUsage(in: work.id, of: work.agent)
        } label: {
            HStack(spacing: 12) {
                if limits.isEmpty {
                    Image(systemName: "gauge.with.dots.needle.33percent").font(.system(size: 12.5)).foregroundStyle(theme.text3)
                    Text("How much of your plan is left").font(.ui(12.5)).foregroundStyle(theme.text2)
                    Spacer(minLength: 4)
                } else {
                    ForEach(limits) { limit in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(limit.brief).font(.ui(11)).foregroundStyle(theme.text3)
                                Text("\(limit.leftWords) left").font(.ui(11.5, .semibold))
                                    .foregroundStyle(limit.level == .fine ? theme.text : theme.text(limit.light))
                            }
                            .lineLimit(1)
                            LeftBar(limit: limit, height: 3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.text3)
            }
            .animation(Motion.quick, value: limits)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(theme.ink.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("See what used the most")
        .accessibilityLabel("Usage")
    }

    private func models(_ agent: WorkingAgent?, _ work: Work) -> [String] {
        var names = agent?.models ?? []
        if !work.model.isEmpty, !names.contains(work.model) { names.insert(work.model, at: 0) }
        return names
    }

    private func choose(_ permissions: Permissions, for work: Work) {
        refused = false
        Task { refused = await !model.allow(permissions, in: work) }
    }

    private func addFolder(to work: Work) {
        let name = model.agentName(for: work)
        model.chooseFolder(prompt: "It may use this", message: "Another folder that \(name) may use for this work") { path in
            model.perform(.addFolder(work: work.id, path))
        }
    }
}

private struct FolderTab: View {
    let text: String
    let isOn: Bool
    /// Takes it away again. The one that the work began in stays.
    var remove: (() -> Void)?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.code(11.5, .medium)).foregroundStyle(isOn ? theme.text : theme.text2).lineLimit(1).truncationMode(.middle)
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.text3).frame(width: 14, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help("It may not use this folder anymore")
                .accessibilityLabel("Take \(text) away from it")
            }
        }
        .help(text)
        .padding(.leading, 10)
        .padding(.trailing, remove == nil ? 10 : 6)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(isOn ? 0.14 : 0.06)))
    }
}
