import CoreImage.CIFilterBuiltins
import StarfenKit
import SwiftUI

/// The app's own icon, from the official files.
enum AppIcon {
    @MainActor static let image = Bundled.file("starfen-white-bg-1024.png", from: "brand").flatMap(NSImage.init(contentsOf:))
}

/// The Working Agents that were found, what each starts with, and where the Personal Agent's work may go.
struct CrewPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var model = model
        let machine = model.world.machine
        let name = model.world.personal.name
        PageHead(title: "Agents", about: "The Working Agents found on \(model.home), and what each starts with.")
        ForEach(model.world.agents) { agent in
            CrewCard(agent: agent, isThinking: $model.openThinking.isAt("crew.\(agent.id)"))
                .zIndex(model.openThinking == "crew.\(agent.id)" ? 1 : 0)
        }
        if machine.others > 0 {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(machine.others == 1 ? "One more agent is" : "\(Self.count(machine.others)) more agents are") on \(model.home). Starfen can’t run \(machine.others == 1 ? "it" : "them") yet.")
                    .font(.ui(12.5)).foregroundStyle(theme.text2)
                Text("More Working Agents come with later versions, and show up here by themselves.")
                    .font(.ui(11.5)).foregroundStyle(theme.text3)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.bottom, 28)
        }
        SettingsPart(title: "Work that \(name) gives", foot: "For any other folder it asks you, each time.") {
            FormRow(isFirst: true) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hands it over by itself").font(.ui(13.5, .medium))
                    Text(model.world.personal.handsOver
                        ? "\(name) gives them work without asking you first, and tells you that it did."
                        : "\(name) shows you the work first, and waits for your yes.")
                        .font(.ui(11.5)).foregroundStyle(theme.text3)
                        .turns(model.world.personal.handsOver)
                        .animation(Motion.quick, value: model.world.personal.handsOver)
                }
                Spacer(minLength: 8)
                Toggle2(isOn: Binding(get: { model.world.personal.handsOver }, set: { model.perform(.setHandsOver($0)) }), light: .green)
                    .accessibilityLabel("\(name) hands work over by itself")
            }
            FormRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text("At once").font(.ui(13.5, .medium))
                    Text("How many pieces of work \(name) may have going at a time.").font(.ui(11.5)).foregroundStyle(theme.text3)
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    step("minus", "Less at once") { model.perform(.setAtOnce(machine.atOnce - 1)) }
                    Text("\(machine.atOnce)").font(.round(13, .bold)).frame(minWidth: 20)
                        .contentTransition(.numericText(value: Double(machine.atOnce)))
                        .animation(Motion.quick, value: machine.atOnce)
                    step("plus", "More at once") { model.perform(.setAtOnce(machine.atOnce + 1)) }
                }
                .padding(2)
                .background(Capsule().fill(theme.ink.opacity(0.08)))
            }
            FormRow {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Where its work may go").font(.ui(13.5, .medium))
                    Flow(spacing: 7, lineSpacing: 6) {
                        ForEach(machine.folders, id: \.self) { folder in
                            // A long way keeps both ends: where it begins, and the folder itself.
                            Text(folder).font(.code(12)).foregroundStyle(theme.text2)
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: 230)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(0.08)))
                                .help(folder)
                                .transition(.opacity)
                                .contextMenu {
                                    Button("Its work may not go here anymore", role: .destructive) { model.perform(.removeWorkFolder(folder)) }
                                }
                        }
                        Button(action: addFolder) {
                            Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(theme.text3)
                                .frame(width: 28, height: 26)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(0.08)))
                        }
                        .buttonStyle(PressStyle())
                        .help("Add a folder")
                        .accessibilityLabel("Add a folder where its work may go")
                    }
                }
                .padding(.vertical, 12)
                .animation(Motion.fold, value: machine.folders)
                Spacer(minLength: 0)
            }
        }
        OwnFoldersPart()
    }

    static func count(_ number: Int) -> String {
        ["Zero", "One", "Two", "Three", "Four", "Five", "Six"][safe: number] ?? "\(number)"
    }

    private func step(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(theme.text2)
                .frame(width: 22, height: 22).contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(help)
    }

    private func addFolder() {
        model.chooseFolder(prompt: "Work may go here", message: "A folder that \(model.world.personal.name) may give work in") { path in
            model.perform(.addWorkFolder(path))
        }
    }
}

/// One Working Agent: whether it is on, what it starts with, and whether the Personal Agent may give it work.
/// Its mark says the last: with a ring and the Personal Agent beside it, it takes such work. A click changes that.
private struct CrewCard: View {
    let agent: WorkingAgent
    /// Whether the slider for how hard it thinks is open.
    @Binding var isThinking: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let name = model.world.personal.name
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { model.perform(.setLed(agent: agent.id, !agent.canBeLed)) } label: {
                    AgentIcon(agent: agent.id, name: agent.name, size: 36)
                        .overlay {
                            RoundedRectangle(cornerRadius: 36 * 0.3, style: .continuous)
                                .strokeBorder(Brand.violet, lineWidth: 2)
                                .shadow(color: Brand.violet.opacity(0.7 * theme.glow), radius: 5)
                                .opacity(agent.canBeLed ? 1 : 0)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            LeadsBadge(emoji: model.world.personal.emoji, size: 17)
                                .scaleEffect(agent.canBeLed ? 1 : 0.3)
                                .opacity(agent.canBeLed ? 1 : 0)
                                .offset(x: 6, y: 6)
                        }
                }
                .buttonStyle(PressStyle(scale: 0.92))
                .pointerStyle(.link)
                .help(agent.canBeLed ? "Keep it to yourself" : "Let \(name) give it work")
                .accessibilityLabel("\(name) may give \(agent.name) work")
                .accessibilityValue(agent.canBeLed ? "On" : "Off")
                VStack(alignment: .leading, spacing: 1) {
                    Text(agent.name).font(.ui(15, .semibold)).lineLimit(1)
                    Text(agent.canBeLed ? "\(name) may give it work" : "Only you give it work")
                        .font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).turns(agent.canBeLed)
                }
                Spacer(minLength: 4)
                Toggle2(isOn: Binding(get: { agent.isOn }, set: { model.perform(.setAgentOn(agent.id, $0)) }))
                    .accessibilityLabel("\(agent.name) is on")
            }
            Flow(spacing: 6, lineSpacing: 6) {
                Menu {
                    ForEach(agent.models.isEmpty ? [agent.model] : agent.models, id: \.self) { name in
                        Button(name) { model.perform(.setAgentModel(agent.id, name)) }
                    }
                } label: {
                    Chooser(label: "Starts with", value: agent.model.isEmpty ? "its own choice" : agent.model)
                }
                Button { withAnimation(Motion.fold) { isThinking.toggle() } } label: {
                    Chooser(label: "thinks", value: agent.effort.title, isOpen: isThinking)
                }
                .accessibilityHint(isThinking ? "Folds the slider away" : "Opens a slider")
                if agent.canBeLed {
                    Menu {
                        ForEach(agent.modes, id: \.self) { permissions in
                            Button(permissions.habit) { model.perform(.setAgentPermissions(agent.id, permissions)) }
                        }
                    } label: {
                        Chooser(label: "", value: agent.permissions.short, face: model.world.personal.emoji)
                    }
                    .help("How far it goes with work that \(name) gave it")
                    .accessibilityLabel("With work from \(name): \(agent.permissions.habit)")
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .padding(.top, 9)
            if isThinking {
                EffortSlider(levels: EffortLevel.all, level: agent.effort.rawValue) { id in
                    if let effort = Effort(rawValue: id) { model.perform(.setAgentEffort(agent.id, effort)) }
                } title: {
                    Text("How hard it thinks when something new begins").font(.ui(12.5, .medium)).foregroundStyle(theme.text2).lineLimit(1)
                }
                .padding(.horizontal, -5)
                .padding(.top, 10)
                .geometryGroup()
                .transition(.lightsUp)
                .zIndex(1)
            }
            HStack(spacing: 8) {
                let quota = agent.usage.fullest(at: model.world.now)
                if !agent.note.isEmpty { Text(agent.note).lineLimit(1).fixedSize() }
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.ink.opacity(0.12))
                        Capsule().fill(quota?.level == .fine ? Brand.green : Brand.ember)
                            .frame(width: geometry.size.width * (quota?.used ?? 0) / 100)
                    }
                }
                .frame(minWidth: 40, maxWidth: .infinity)
                .frame(height: 4)
                Text(quotaText(quota)).lineLimit(1).fixedSize()
            }
            .font(.ui(11))
            .foregroundStyle(theme.text3)
            .frame(minHeight: 16)
            .padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(theme.edge).frame(height: 1) }
            .padding(.top, 10)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .glass(.sheet, in: shape)
        .glowsAtTheEnd(radius: 16)
        .padding(.bottom, 12)
        .contentShape(shape)
        .contextMenu {
            Button(agent.canBeLed ? "Only you give it work" : "Let \(name) give it work") { model.perform(.setLed(agent: agent.id, !agent.canBeLed)) }
            Button("Copy how to go on in a terminal") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(agent.command, forType: .string)
            }
            .disabled(agent.command.isEmpty)
        }
        .opacity(agent.isOn ? 1 : 0.62)
        .animation(Motion.fold, value: agent)
    }

    private func quotaText(_ quota: Usage.Limit?) -> String {
        guard let quota else { return "runs on \(model.home) · no plan" }
        let percent = "\(Int(quota.used.rounded()))%"
        if let back = quota.back(model.clock) { return "\(percent) · resets \(back)" }
        return "\(percent) of the \(quota.brief.lowercased())"
    }
}

/// What is chosen for something, with the way to choose another.
private struct Chooser: View {
    let label: String
    let value: String
    var isOpen = false
    /// The Personal Agent's emoji, where its small picture stands for the label.
    var face: String?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if let face {
                Orb(emoji: face, size: 15, isLive: false)
            } else {
                Text(label).font(.ui(12, .medium)).foregroundStyle(theme.text3)
            }
            Text(value).font(.ui(12, .semibold)).foregroundStyle(theme.text).turns(value)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.text3).rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 27)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.ink.opacity(0.08)))
        .fixedSize()
        .contentShape(Rectangle())
    }
}

/// A code for a camera, with the mark in its middle.
struct QRCode: View {
    let text: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white)
            if let image = Self.image(text) {
                Image(nsImage: image).resizable().interpolation(.none).padding(8)
            }
            BrandMark(size: 20)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white))
        }
        .accessibilityLabel("A code to scan with the new device")
    }

    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "H"
        guard let output = filter.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
