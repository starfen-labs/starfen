import AppKit
import StarfenKit
import SwiftUI

/// A Working Agent by its maker's own mark, as the maker gives it out: nothing of it is redrawn or recolored.
/// One whose mark isn't here goes by two letters.
struct AgentIcon: View {
    /// The agent's ID, such as `claude-code`.
    let agent: String
    /// What it is called, for the letters of one without a mark.
    var name = ""
    var size: CGFloat = 26
    /// On the Island, which stays at night under any sky.
    var onBlack = false
    /// Whether it stands by itself, without a tile under it.
    var isBare = false
    @Environment(\.theme) private var theme

    var body: some View {
        let isNight = onBlack || theme.sky == .night
        if let mark = AgentMarks.image(agent, isNight: isNight) {
            let inner = isBare ? size : size * 0.62
            Image(nsImage: mark).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: inner, height: inner)
                .frame(width: size, height: size)
                .background {
                    if !isBare {
                        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                            .fill(onBlack ? Color.white.opacity(0.1) : isNight ? theme.ink.opacity(0.09) : Color.white.opacity(0.8))
                    }
                }
                .accessibilityLabel(name.isEmpty ? agent : name)
        } else {
            Monogram(letters: Monograms.letters(for: name.isEmpty ? agent : name), light: nil, size: size, onBlack: onBlack)
        }
    }
}

/// The marks of the agents' makers, from the files that they give out themselves.
enum AgentMarks {
    /// The file of each agent that has one. Two of them come in a form for night and one for day.
    private static let files: [String: (night: String, day: String)] = [
        "claude-code": ("claude-code", "claude-code"),
        "codex": ("codex-night", "codex-day"),
        "opencode": ("opencode-night", "opencode-day"),
        "chatgpt": ("chatgpt-night", "chatgpt-day"),
    ]
    private static var loaded: [String: NSImage] = [:]

    static func image(_ agent: String, isNight: Bool) -> NSImage? {
        guard let names = files[agent] else { return nil }
        let name = isNight ? names.night : names.day
        if let image = loaded[name] { return image }
        guard let image = Bundled.file("agents/\(name).svg").flatMap(NSImage.init(contentsOf:)), image.isValid else { return nil }
        loaded[name] = image
        return image
    }
}

/// A Working Agent whose own mark isn't here: a rounded square with two letters.
struct Monogram: View {
    let letters: String
    var light: Light? = .green
    var size: CGFloat = 26
    /// On the Island, which stays at night under any sky.
    var onBlack = false
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
        Text(letters)
            .font(.round(size * 0.4, .bold))
            .foregroundStyle(onBlack ? Color.white : theme.text)
            .frame(width: size, height: size)
            .background(shape.fill(onBlack ? Color.white.opacity(0.09) : theme.ink.opacity(0.07)))
            .overlay {
                if let light {
                    shape.strokeBorder(light.color.opacity(theme.sky == .day && !onBlack ? 1 : 0.85), lineWidth: 1.5)
                } else {
                    shape.strokeBorder(theme.ink.opacity(0.22), lineWidth: 1.5)
                }
            }
            .shadow(color: (light?.color ?? .clear).opacity(0.6 * (onBlack ? 1 : theme.glow)), radius: size * 0.22)
    }
}

/// How far something is, as a ring.
struct ProgressRing: View {
    var fraction: Double
    var light: Light = .green
    var size: CGFloat = 16
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Circle().stroke(theme.ink.opacity(0.16), lineWidth: size * 0.2)
            Circle().trim(from: 0, to: fraction).stroke(light.color, lineWidth: size * 0.2).rotationEffect(.degrees(-90))
        }
        .padding(size * 0.1)
        .frame(width: size, height: size)
        .animation(Motion.glide, value: fraction)
    }
}

/// A green tick: done. Or a red mark: it ended, and something went wrong.
struct DoneMark: View {
    var size: CGFloat = 16
    var wentWrong = false
    @Environment(\.theme) private var theme

    var body: some View {
        let light = wentWrong ? Light.flare : .green
        Image(systemName: wentWrong ? "exclamationmark" : "checkmark")
            .font(.system(size: size * 0.5, weight: .heavy))
            .foregroundStyle(theme.text(light))
            .frame(width: size, height: size)
            .background(Circle().fill(light.color.opacity(0.16)))
    }
}

/// A small light that says something is live.
struct StatusDot: View {
    var light: Light = .green
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(light.color).frame(width: size, height: size).shadow(color: light.color.opacity(0.6), radius: 3)
            .animation(Motion.quick, value: light)
    }
}

/// A short label in a capsule. With a light, it takes that color.
struct Pill: View {
    let text: String
    var light: Light?
    var icon: String?
    var dot = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if dot, let light { StatusDot(light: light, size: 6) }
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
            Text(text)
        }
        .font(.ui(11.5, .semibold))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(foreground)
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(Capsule().fill(light.map { $0.color.opacity(theme.sky == .day ? 0.2 : 0.14) } ?? theme.ink.opacity(0.08)))
    }

    private var foreground: Color {
        guard let light else { return theme.text2 }
        return theme.text(light)
    }
}

/// A key on the keyboard.
struct Kbd: View {
    let keys: String
    @Environment(\.theme) private var theme

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.round(10.5, .semibold))
            .foregroundStyle(theme.text3)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.ink.opacity(0.09)))
            .fixedSize()
    }
}

/// How a button looks: what it is for decides its color.
enum ButtonKind: Sendable {
    case plain, go, ask, violet, quiet
    /// For what is gone afterwards.
    case danger
}

enum ButtonSize: Sendable {
    case small, regular, roomy, large
    /// For the one button of a page.
    case grand

    var height: CGFloat { self == .small ? 24 : self == .regular ? 28 : self == .roomy ? 32 : self == .large ? 36 : 44 }
    var padding: CGFloat { self == .small ? 10 : self == .regular ? 13 : self == .roomy ? 14 : self == .large ? 18 : 30 }
    var font: CGFloat { self == .small ? 11.5 : self == .regular ? 12.5 : self == .roomy ? 13 : self == .large ? 13.5 : 15 }
}

/// The brand's button: a capsule that shrinks when pressed and springs back.
struct StarButtonStyle: ButtonStyle {
    var kind: ButtonKind = .plain
    var size: ButtonSize = .regular
    var wide = false
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(size.font, .semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, size.padding)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: size.height)
            .background(Capsule().fill(fill))
            .shadow(color: halo, radius: 8, y: 2)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(Motion.spring, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .go, .ask: Brand.onAurora
        case .violet, .danger: .white
        case .quiet: theme.text2
        case .plain: theme.text
        }
    }

    private var fill: Color {
        switch kind {
        case .go: Brand.green
        case .ask: Brand.ember
        case .violet: Brand.violet
        case .danger: Color(hex: 0xE5484D)
        case .quiet: .clear
        case .plain: theme.sky == .night ? theme.ink.opacity(0.13) : Color.white.opacity(0.85)
        }
    }

    private var halo: Color {
        switch kind {
        case .go: Brand.green.opacity(0.28 * theme.glow)
        case .ask: Brand.ember.opacity(0.26 * theme.glow)
        case .violet: Brand.violet.opacity(0.3 * theme.glow)
        case .plain: theme.sky == .day ? theme.shadow.opacity(0.5) : .clear
        case .danger: Brand.flare.opacity(0.26 * theme.glow)
        case .quiet: .clear
        }
    }
}

extension ButtonStyle where Self == StarButtonStyle {
    static func star(_ kind: ButtonKind = .plain, size: ButtonSize = .regular, wide: Bool = false) -> StarButtonStyle {
        StarButtonStyle(kind: kind, size: size, wide: wide)
    }
}

/// A button for what is gone afterwards. It asks once, right where it is, and says what that means.
struct AsksOnce: View {
    let what: String
    let question: String
    /// Whether it can't be undone. What can be isn't red.
    var isGrave = true
    let go: () -> Void
    @Environment(\.theme) private var theme
    @State private var asks = false

    var body: some View {
        HStack(spacing: 6) {
            if asks {
                Text(question).font(.ui(12.5)).lineSpacing(2).foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, 6)
                Button("Cancel") { withAnimation(Motion.quick) { asks = false } }.buttonStyle(.star(.quiet, size: .small)).fixedSize()
                Button(what, action: yes).buttonStyle(.star(isGrave ? .danger : .violet, size: .small)).fixedSize()
            } else {
                Button { withAnimation(Motion.quick) { asks = true } } label: { Text(what).foregroundStyle(isGrave ? theme.text(.flare) : theme.text) }
                    .buttonStyle(.star(.plain, size: .small)).fixedSize()
            }
        }
        .transition(.swaps)
        .frame(minHeight: 24, alignment: .leading)
    }

    /// The second click of a double click was meant for the button before, which may have stood at the same place.
    private func yes() {
        if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount > 1 { return }
        go()
    }
}

/// What is chosen, as a button that opens the system's own menu to choose something else.
struct PopUp<Items: View>: View {
    let title: String
    var icon: AnyView?
    /// Whether it stands for a choice that wasn't made yet.
    var isEmpty = false
    @ViewBuilder var items: Items
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 7) {
                if let icon { icon }
                Text(title).font(.ui(12.5, .medium)).foregroundStyle(isEmpty ? theme.text2 : theme.text).lineLimit(1).truncationMode(.middle)
                    .contentTransition(.opacity)
                Image(systemName: isEmpty ? "plus" : "chevron.up.chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(theme.text3)
            }
            .padding(.leading, icon == nil ? 11 : 7)
            .padding(.trailing, 9)
            .frame(height: 28)
            .background(Capsule().fill(theme.ink.opacity(isOver ? 0.12 : 0.075)))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .hovers($isOver)
        .accessibilityLabel(title)
    }
}

/// Anything that can be pressed and should feel like it: it shrinks, and springs back.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    /// What happens as soon as it is pressed, for what need not wait until it is let go.
    var onPress: (() -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.spring, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { if configuration.isPressed { onPress?() } }
    }
}

/// A control in the window's bar: a capsule of glass.
struct CapsuleControl<Content: View>: View {
    var square = false
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) { content }
            .font(.ui(12.5, .medium))
            .foregroundStyle(theme.text2)
            .lineLimit(1)
            .padding(.horizontal, square ? 0 : 12)
            .frame(width: square ? 32 : nil, height: 32)
            .glass(.control, radius: 16, shadow: false)
    }
}

/// A path on this computer, as agents and files name it.
struct PathText: View {
    let path: String
    var size: CGFloat = 12
    @Environment(\.theme) private var theme

    init(_ path: String, size: CGFloat = 12) {
        self.path = path
        self.size = size
    }

    var body: some View {
        Text(path).font(.code(size)).foregroundStyle(theme.text(.glacier)).lineLimit(1).truncationMode(.middle)
    }
}

/// A small heading over a group.
struct GroupLabel: View {
    let text: String
    @Environment(\.theme) private var theme

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.ui(11.5, .semibold)).foregroundStyle(theme.text3)
    }
}

/// A switch, drawn as the design has it: green when on.
struct Toggle2: View {
    @Binding var isOn: Bool
    var light: Light = .green
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            withAnimation(Motion.spring) { isOn.toggle() }
        } label: {
            Capsule()
                .fill(isOn ? light.color : theme.ink.opacity(0.16))
                .frame(width: 34, height: 20)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 16, height: 16).padding(2).shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                }
                // Most of them stand for something that the server changes, which is after the click.
                .animation(Motion.spring, value: isOn)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// For a sign that something is on its way. Most times it is there before anybody could read the sign, which would only flash.
private struct ComesLate: ViewModifier {
    let isSeen: Bool
    @State private var isDue = false
    @Environment(\.isPicture) private var isPicture

    func body(content: Content) -> some View {
        content.opacity(isDue || isPicture ? 1 : 0).task(id: isSeen) {
            isDue = false
            guard isSeen, (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
            withAnimation(.easeIn(duration: 0.25)) { isDue = true }
        }
    }
}

extension View {
    /// It comes softly, and only for whoever waits longer than a moment.
    func comesLate(seen isSeen: Bool = true) -> some View { modifier(ComesLate(isSeen: isSeen)) }

    /// Words that look different now give way to how they were. With their color, their weight or their letters in motion, they'd
    /// be painted anew for each picture, and wait each time until the system is done with the last.
    func turns(_ look: some Hashable, _ way: AnyTransition = .opacity, alignment: Alignment = .leading) -> some View {
        ZStack(alignment: alignment) { id(look).transition(way) }
    }
}
