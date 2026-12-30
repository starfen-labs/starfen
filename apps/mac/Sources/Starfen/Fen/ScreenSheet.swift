import StarfenKit
import SwiftUI

/// The screen of the Personal Agent's computer as a sheet of glass over the talk: looked at for a moment, or used once the
/// user takes over. It shows what the page of the computer shows, without leaving the talk for it.
struct ScreenSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// The one it is about. It stays in sight while the sheet goes, also when the computer is gone.
    @State private var kept: Computer?
    @State private var isOver = false

    /// What is around the screen: the edge of the sheet, its head, and the room kept for what is asked under the screen.
    private static let edge: CGFloat = 12, head: CGFloat = 40, gap: CGFloat = 10, under: CGFloat = 92
    /// How wide the screen is for its height.
    private static let shape: CGFloat = 1.6

    /// How large the screen is in a room. What is asked under it has its room from the start, so the screen never gets smaller.
    static func screen(in room: CGSize) -> CGSize {
        let high = room.height - 44 - 2 * edge - head - 2 * gap - under
        let wide = max(360, min(1100, room.width - 72 - 2 * edge, high * shape))
        return CGSize(width: wide.rounded(), height: (wide / shape).rounded())
    }

    /// Where the sheet lies in a room while nothing is asked under its screen. What it grows out of goes there.
    static func place(in room: CGSize) -> CGRect {
        let screen = screen(in: room)
        let size = CGSize(width: screen.width + 2 * edge, height: screen.height + 2 * edge + head + gap)
        return CGRect(x: ((room.width - size.width) / 2).rounded(), y: ((room.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    var body: some View {
        GeometryReader { room in
            ZStack {
                if let computer = model.world.computer ?? kept { sheet(computer, screen: Self.screen(in: room.size)) }
            }
            .frame(width: room.size.width, height: room.size.height)
        }
        .onAppear { kept = model.world.computer }
        .onChange(of: model.world.computer == nil) { _, isGone in if isGone { model.overlay = nil } }
    }

    private func sheet(_ computer: Computer, screen: CGSize) -> some View {
        let name = model.world.personal.name
        let isUser = computer.turn == .user
        let hasBar = computer.isOn && (isUser || (computer.handover != nil && !model.putOff.contains(computer.id)))
        let told = [FenComputer.told(computer.power), model.glance?.told(for: name) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(spacing: Self.gap) {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.text2).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(computer.name).font(.ui(15, .semibold)).tracking(-0.2).lineLimit(1)
                        PowerDot(power: computer.power)
                    }
                    Text(told).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                close(isUser: isUser)
            }
            .padding(.leading, 4)
            .frame(height: Self.head)
            ComputerScreen(computer: computer, isFramed: false)
                .frame(width: screen.width, height: screen.height)
                .overlay(alignment: .bottom) { hint.opacity(computer.isOn && !isUser && !hasBar && isOver ? 1 : 0) }
                .hovers($isOver)
            if hasBar {
                HandoverBar(computer: computer, isPlain: true).transition(.opacity)
            }
        }
        .frame(width: screen.width)
        .padding(Self.edge)
        .glass(.solid, radius: 24)
        .animation(Motion.fold, value: hasBar)
        .animation(Motion.quick, value: told)
        .animation(Motion.hover, value: isOver)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The screen of \(computer.name)")
    }

    /// What a click on the screen does, said while the pointer is over it.
    private var hint: some View {
        Text("Click to take over")
            .font(.ui(12, .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(Capsule().fill(Color(hex: 0x05060A).opacity(0.82)))
            .fixedSize()
            .padding(.bottom, 12)
            .allowsHitTesting(false)
    }

    private func close(isUser: Bool) -> some View {
        Button {
            model.overlay = nil
        } label: {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.text2)
                .frame(width: 26, height: 26)
                .glass(.control, radius: 13, shadow: false)
        }
        .buttonStyle(PressStyle())
        // While the user has the pointer, Escape is a key of that computer.
        .keyboardShortcut(isUser ? nil : model.closesPanel)
        .help(isUser ? "Close (⌘J)" : "Close (esc)")
        .accessibilityLabel("Close")
    }
}

extension AppModel {
    /// How its computer stands right now, for the talk. Nil while it isn't on.
    var glance: ComputerGlance? { world.computer.flatMap { ComputerGlance($0, isAtIt: isAtItsComputer) } }

    /// Whether its screen is in front of the user: on its page, or on the sheet over anything else.
    var hasScreenInSight: Bool { overlay == .screen || (overlay == nil && tab == .fen && fenView == .computer) }

    /// Where its drop of glass is in the window, while the talk that it stands in is on screen.
    var dropPlace: CGRect? { tab == .fen && fenView == .today ? screenDrop.place : nil }

    /// Where the gear of its computer is in the window, while the page that it stands on is on screen.
    var gearPlace: CGRect? { tab == .fen && fenView == .computer ? computerGear.place : nil }

    /// Lays its screen over the window. It comes out of what was clicked, or of its drop of glass.
    func showScreen(from place: CGRect? = nil) {
        guard world.computer != nil, overlay != .screen else { return }
        screenFrom = place ?? dropPlace
        overlay = .screen
    }

    /// The key for the turn: gives the computer back, or takes it over with its screen in sight.
    func pressTurn() {
        guard let computer = world.computer, let key = TurnKey(computer, isInSight: hasScreenInSight) else { return }
        switch key {
        case .giveBack:
            perform(.giveBack)
        case .takeOver(let opens):
            if opens { showScreen() }
            perform(.takeOver)
        }
    }
}
