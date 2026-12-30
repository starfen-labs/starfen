import StarfenKit
import SwiftUI

/// The drop beside the search. It is there only while an update has something to say, and a click opens its card.
struct UpdateDrop: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private static let font = NSFont.systemFont(ofSize: 13, weight: .medium)

    /// How much room it takes with these words, and with the gap after it.
    static func room(for words: String) -> CGFloat {
        ceil((words as NSString).size(withAttributes: [.font: font]).width) + 54
    }

    var body: some View {
        let updates = model.updates
        if let drop = updates.update.drop(atWork: updates.atWork.count) {
            Button { updates.isOpen.toggle() } label: {
                HStack(spacing: 7) {
                    UpdateSign(sign: drop.sign)
                    Text(drop.words).font(.ui(13, .medium)).monospacedDigit().foregroundStyle(theme.text).lineLimit(1).fixedSize()
                        .contentTransition(.numericText())
                }
                .padding(.leading, 10)
                .padding(.trailing, 13)
                .frame(height: 32)
                .glass(.control, radius: 16, shadow: false)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .help("The update of Starfen")
            .accessibilityLabel("Update: \(drop.words)")
            .animation(Motion.quick, value: drop.words)
            .transition(.asymmetric(
                insertion: .scale(scale: 0.8, anchor: .top).combined(with: .offset(y: -14)).combined(with: .opacity),
                removal: .scale(scale: 0.8).combined(with: .opacity)
            ))
        }
    }
}

/// The sign of the drop: an arrow, a ring that fills or turns, a light, a tick, or a dot for what went wrong.
private struct UpdateSign: View {
    let sign: Update.Sign
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which of them it is. How far a ring is makes it no other sign.
    private var kind: Int {
        switch sign {
        case .arrow: 0
        case .part: 1
        case .turning: 2
        case .light: 3
        case .tick: 4
        case .trouble: 5
        }
    }

    var body: some View {
        ZStack {
            switch sign {
            case .arrow:
                Image(systemName: "arrow.down").font(.system(size: 11.5, weight: .bold)).foregroundStyle(theme.text2).transition(.sign)
            case .part(let part):
                ZStack {
                    Circle().stroke(theme.ink.opacity(0.16), lineWidth: 2.2)
                    Circle().trim(from: 0, to: max(0.02, part)).stroke(Brand.violet, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: part)
                }
                .padding(2)
                .transition(.sign)
            case .turning:
                Lights<TurningView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
                    view.color = Light.violet.layerColor()
                    view.track = (theme.sky == .night ? NSColor.white : NSColor.black).withAlphaComponent(0.16).cgColor
                }
                .transition(.sign)
            case .light:
                StatusDot(light: .green, size: 8).transition(.sign)
            case .tick:
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text(.green)).transition(.sign)
            case .trouble:
                StatusDot(light: .flare, size: 8).transition(.sign)
            }
        }
        .frame(width: 16, height: 16)
        .animation(Motion.spring, value: kind)
        .accessibilityHidden(true)
    }
}

extension AnyTransition {
    /// A small sign takes the place of another: it grows in while the other one goes.
    fileprivate static var sign: AnyTransition { .scale(scale: 0.5).combined(with: .opacity) }
}

/// The card under the drop: what is new in a version, how far it is, and what to do about it.
struct UpdateCard: View {
    static let width: CGFloat = 344
    /// How far under the top of the window it begins, and how far from its right edge.
    private static let top: CGFloat = 53, trailing: CGFloat = 14
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let updates = model.updates, working = updates.atWork
        let card = updates.isOpen ? updates.update.card(atWork: working.count, clock: model.clock, hasServer: model.isHere) : nil
        ZStack(alignment: .topTrailing) {
            if let card {
                VStack(alignment: .leading, spacing: 0) {
                    inside(card, working: working).id(card.title).transition(.swaps)
                }
                .padding(.init(top: 22, leading: 22, bottom: 18, trailing: 22))
                .frame(width: Self.width, alignment: .leading)
                .glass(.solid, radius: 28)
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                // The bar above it is no place beside it: the drop there closes it by itself.
                .background { ClosesOutside(isCovered: model.overlay != nil || model.folderAsk != nil) { updates.isOpen = false }.padding(.top, -Self.top) }
                .animation(Motion.fold, value: card.title)
                .transition(.scale(scale: 0.86, anchor: UnitPoint(x: 0.5, y: -0.05)).combined(with: .opacity))
            }
        }
        .padding(.top, Self.top)
        .padding(.trailing, Self.trailing)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .animation(Motion.arrive, value: card != nil)
        .onChange(of: model.overlay) { if model.overlay != nil, model.overlay != .machine { updates.isOpen = false } }
    }

    @ViewBuilder private func inside(_ card: Update.Card, working: [AtWork]) -> some View {
        CardHead(title: card.title, about: card.about)
        if !card.lines.isEmpty {
            rows { ForEach(card.lines, id: \.self) { line in row { Text(line).font(.ui(13)).fixedSize(horizontal: false, vertical: true) } } }
        }
        if card.listsWork, !working.isEmpty {
            rows {
                ForEach(working.prefix(4)) { one in
                    row {
                        Text(one.title).font(.ui(13, .semibold)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 10)
                        Text(one.who).font(.ui(12)).foregroundStyle(theme.text3).lineLimit(1).fixedSize()
                    }
                }
                if working.count > 4 { row { Text("And \(working.count - 4) more").font(.ui(13)).foregroundStyle(theme.text3) } }
            }
        }
        if let part = card.part {
            GeometryReader { room in
                Capsule().fill(Brand.violet).frame(width: max(4, room.size.width * part)).animation(.linear(duration: 0.25), value: part)
            }
            .frame(height: 4)
            .background(Capsule().fill(theme.ink.opacity(0.1)))
            .padding(.top, 18)
        }
        HStack(spacing: 10) {
            if let left = card.left {
                Button(left.words) { model.updates.does(left.act) }
                    .buttonStyle(.plain).font(.ui(13, .semibold))
                    .foregroundStyle(left.tone == .danger ? theme.text(.flare) : left.tone == .link ? theme.text(.violet) : theme.text2)
                    .pointerStyle(.link)
            }
            Spacer(minLength: 0)
            Button(card.right.words) { model.updates.does(card.right.act) }
                .buttonStyle(.star(card.right.tone == .go ? .go : .plain, size: .roomy)).fixedSize()
        }
        .padding(.top, 18)
    }

    /// Lines with a rule over each, and one under the last.
    private func rows(@ViewBuilder _ lines: () -> some View) -> some View {
        VStack(spacing: 0) {
            lines()
            theme.edge.frame(height: 1)
        }
        .padding(.top, 16)
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            theme.edge.frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
        }
    }
}

/// What the window shows while a new version is put in: all of it steps back behind a veil that says what goes on.
struct UpdateCurtain: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let curtain = model.updates.update.curtain(agent: model.world.personal.name, hasServer: model.isHere)
        ZStack {
            if let curtain {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    theme.windowBackground.opacity(theme.sky == .night ? 0.5 : 0.42)
                    VStack(spacing: 5) {
                        if let icon = AppIcon.image {
                            Image(nsImage: icon).resizable().interpolation(.high).frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .shadow(color: Color(.sRGB, red: 0.16, green: 0.18, blue: 0.39, opacity: 0.2), radius: 13, y: 8)
                                .padding(.bottom, 9)
                        }
                        Text(curtain.title).font(.ui(15, .semibold))
                        Text(curtain.about).font(.ui(13)).foregroundStyle(theme.text2)
                    }
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.4), value: curtain != nil)
    }
}

/// The row of the settings that tells the version, and what goes on with a new one.
struct UpdateRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let updates = model.updates, row = updates.update.row(atWork: updates.atWork.count, clock: model.clock)
        FormRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.ui(13.5, .medium)).lineLimit(1).turns(row.title)
                if !row.about.isEmpty {
                    Text(row.about).font(.ui(11.5)).monospacedDigit().foregroundStyle(row.isTrouble ? theme.text(.ember) : theme.text3)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.numericText())
                        .transition(.swaps)
                }
            }
            .padding(.vertical, 9)
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                ForEach(row.choices) { choice in
                    Button(choice.words) { updates.does(choice.act) }
                        .buttonStyle(.star(choice.tone == .go ? .go : choice.tone == .quiet ? .quiet : choice.tone == .danger ? .danger : .plain, size: .small))
                        .fixedSize()
                        .transition(.opacity)
                }
            }
        }
        // How far it is, as a thin line along the foot of the row.
        .overlay(alignment: .bottomLeading) {
            if let part = row.part {
                GeometryReader { room in
                    Capsule().fill(Brand.violet).frame(width: max(2, room.size.width * part)).animation(.linear(duration: 0.25), value: part)
                }
                .frame(height: 2)
                .padding(.horizontal, 16)
                .transition(.opacity)
            }
        }
        .animation(Motion.fold, value: row.title)
        .animation(Motion.quick, value: row.choices.map(\.words))
    }
}
