import StarfenKit
import SwiftUI

/// Everything at once: who works on what, who waits for the user, and which devices look on.
struct SkyPlace: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filter = SkyFilter.all
    /// Where the pointer is, from -1 to 1 each way: the Sky leans a little after it.
    @State private var lean = CGSize.zero
    /// Where it is in the Sky: the devices under the horizon grow as it comes near.
    @State private var pointer: CGPoint?
    @State private var hovered: SkyMap.Slot?

    var body: some View {
        let map = SkyMap(world: model.world)
        GeometryReader { geometry in
            let frame = SkyFrame(size: geometry.size)
            let dock = SkyDock(frame: frame, devices: model.world.devices.filter { !$0.isHere }, words: Self.width(of: "at \(model.world.machine.name)"))
            let threads = threads(frame, map, dock)
            ZStack(alignment: .topLeading) {
                theme.windowBackground
                Aurora(palette: .all)
                Stars()
                RadialGradient(colors: [theme.base.opacity(0), theme.base.opacity(0.5)], center: UnitPoint(x: 0.5, y: 0.44), startRadius: 0, endRadius: max(geometry.size.width * 0.6, geometry.size.height * 0.55))
                    .allowsHitTesting(false)
                Color.clear.contentShape(Rectangle()).onTapGesture { leave() }
                SkyThreads(threads: threads, places: map.places, filter: filter)
                    .offset(x: lean.width * 7, y: lean.height * 7)
                // What leaves a stack goes behind all that is in it. Here that would be the sky, so these have stacks of their own.
                ZStack {
                    ForEach(threads.filter { !$0.label.isEmpty }) { thread in
                        ThreadLabel(text: thread.label, color: thread.labelColor)
                            .opacity(filter.standing != nil && thread.standing != filter.standing ? 0.25 : 1)
                            .position(thread.middle)
                            .offset(x: lean.width * 7, y: lean.height * 7)
                            .allowsHitTesting(false)
                    }
                }
                pills(frame, map)
                middle(frame)
                ForEach(map.places) { place in card(place, frame) }
                you(frame)
                SkyDockRow(dock: dock, pointer: pointer)
                SkyTop(filter: $filter, map: map)
                    .padding(.horizontal, 28)
                    .padding(.top, 13)
                if model.skyPile != nil {
                    // While a pile lies open, the key that closes the Sky folds the pile first.
                    Button("Show less") { model.skyPile = nil }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .animation(Motion.glide, value: lean)
            .animation(Motion.spring, value: filter)
            .animation(Motion.glide, value: map.places)
            .animation(Motion.fold, value: model.skyPile)
            .onContinuousHover { phase in
                guard !stillSky, !reduceMotion else { return }
                switch phase {
                case .active(let point):
                    lean = CGSize(width: (point.x / geometry.size.width - 0.5) * 2, height: (point.y / geometry.size.height - 0.5) * 2)
                    pointer = point
                case .ended:
                    lean = .zero
                    pointer = nil
                }
            }
        }
        // A pile that came down to one card has nothing left to lay out.
        .onChange(of: map.places.first { $0.slot == model.skyPile }?.count ?? 0) { _, count in
            if count < 2 { model.skyPile = nil }
        }
        .gesture(MagnifyGesture().onEnded { pinch in
            // Pinching into a card opens it: the card becomes the window.
            guard pinch.magnification > 1.15 else { return }
            if let slot = hovered, let place = map.places.first(where: { $0.slot == slot }) {
                model.enter(place.star)
            } else {
                model.overlay = nil
            }
        })
        .onExitCommand { leave() }
    }

    /// A click beside everything folds the pile that lies open. With none open, it leaves the Sky.
    private func leave() {
        if model.skyPile != nil { model.skyPile = nil } else { model.overlay = nil }
    }

    /// How wide a few words are in the small letters of the Sky.
    private static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
    }

    /// One place of the Sky: a card, or a pile with what says how many lie in it. Laid out, the pile is a list there.
    @ViewBuilder private func card(_ place: SkyMap.Place, _ frame: SkyFrame) -> some View {
        let seat = frame.seat(place.slot), origin = frame.origin(of: place.slot)
        let isPile = place.count > 1, isOpen = isPile && model.skyPile == place.slot
        let isDim = filter.standing != nil && place.standing != filter.standing
        SkyCard(
            place: place, seat: seat, lean: lean, isDim: isDim, isHovered: hovered == place.slot, isAway: isOpen,
            lays: isPile ? { model.skyPile = place.slot } : nil
        )
        .overlay(alignment: .bottom) {
            if isPile, !isOpen {
                // Under the edges of the two cards that show.
                PileBadge(place: place) { model.skyPile = place.slot }
                    .alignmentGuide(.bottom) { $0[.top] - 9 - 9 * CGFloat(min(2, place.count - 1)) }
                    .opacity(isDim ? 0.25 : 1)
                    .transition(.opacity)
            }
        }
        // The lower ones open upwards, so that they stay above the ground.
        .overlay(alignment: place.slot.isUpper ? .top : .bottom) {
            if isOpen {
                PileList(place: place, width: seat.width) { model.skyPile = nil }
                    .transition(.scale(scale: 0.96, anchor: place.slot.isUpper ? .top : .bottom).combined(with: .opacity))
            }
        }
        .scaleEffect(frame.scale, anchor: .topLeading)
        .frame(width: seat.width * frame.scale, alignment: .topLeading)
        .offset(x: origin.x + lean.width * seat.depth * 0.5, y: origin.y + lean.height * seat.depth * 0.5)
        .onHover { hovered = $0 ? place.slot : (hovered == place.slot ? nil : hovered) }
        .zIndex(isOpen ? 3 : hovered == place.slot ? 2 : 1)
        .transition(.opacity)
    }

    // MARK: The threads

    private func threads(_ frame: SkyFrame, _ map: SkyMap, _ dock: SkyDock) -> [SkyThread] {
        let world = model.world, k = frame.scale, fen = frame.fen, you = frame.you
        var threads: [SkyThread] = []
        let asked = world.personal.thread.reversed().compactMap { said -> String? in
            if case .user(let text) = said.kind { return text }
            return nil
        }.first
        threads.append(SkyThread(
            id: "asked", from: CGPoint(x: you.x, y: you.y - 33 * k), to: CGPoint(x: fen.x, y: fen.y + 134 * k),
            bend: (0, 0.33, 0, 0.66), colors: [theme.ink], line: .quiet, width: 1.1, opacity: 0.6,
            label: asked.map { "“\(Self.short($0))”" } ?? "", labelColor: theme.ink
        ))
        for place in map.places {
            let slot = place.slot, anchor = frame.anchor(of: slot), side: CGFloat = slot.isRight ? 1 : -1
            let fromFen = CGPoint(x: fen.x + side * 58 * k, y: fen.y + (slot.isUpper ? -20 : 34) * k)
            let fromYou = CGPoint(x: you.x + side * 36 * k, y: you.y - 7 * k)
            switch place.star {
            case .computer:
                threads.append(SkyThread(id: place.id, from: fromFen, to: anchor, colors: [Brand.violet], opacity: 0.9, glow: 5, label: "its own computer", standing: place.standing))
            case .work(let id):
                guard let work = world.work(id) else { continue }
                switch place.standing {
                case .needsYou:
                    threads.append(SkyThread(
                        id: place.id, from: anchor, to: fromYou, bend: slot.isUpper ? (0.4, 0.2, 0.9, 0.6) : (0.29, 0.44, 0.62, 0.91),
                        colors: [Brand.ember], line: .live, width: 1.45, glow: 8, label: "needs you", labelColor: Brand.ember, standing: .needsYou
                    ))
                case .working:
                    let light = (model.light(for: work) ?? .green).color
                    if place.isLed {
                        var label = "gave it"
                        if let at = work.givenBy?.approvedAt { label = "gave · \(model.clock.time(at)) · you said yes" }
                        // The thread of a pile goes to the card on top, and says how many of the pile came this way.
                        let given = place.pile.filter { world.work($0)?.givenBy != nil }.count
                        if place.count > 1 { label = "gave \(given)" }
                        threads.append(SkyThread(
                            id: place.id, from: fromFen, to: anchor, bend: slot.isUpper ? (0.3, 0.18, 0.62, 0.85) : (0.3, 0.2, 0.6, 0.9),
                            colors: [Brand.violet, light], line: .live, width: 1.45, glow: 8, label: label, labelColor: light, standing: .working
                        ))
                    } else {
                        threads.append(SkyThread(
                            id: place.id, from: fromYou, to: anchor, bend: slot.isUpper ? (0.1, 0.4, 0.6, 0.8) : (0.07, 0.48, 0.45, 0.73),
                            colors: [theme.ink.opacity(0.7), light], line: .live, width: 1.25, glow: 6, standing: .working
                        ))
                    }
                case .done:
                    threads.append(SkyThread(
                        id: place.id, from: place.isLed ? fromFen : fromYou, to: anchor,
                        bend: place.isLed ? (0.3, 0.2, 0.6, 0.9) : (slot.isUpper ? (0.1, 0.4, 0.6, 0.8) : (0.07, 0.48, 0.45, 0.73)),
                        colors: [theme.ink], width: 1.6, opacity: 0.34, standing: .done
                    ))
                }
            }
        }
        if nextUp != nil {
            threads.append(SkyThread(
                id: "next", from: CGPoint(x: fen.x - 24 * k, y: fen.y - 60 * k), to: CGPoint(x: fen.x - 126 * k, y: frame.y(104) + 40 * k + 2),
                bend: (0.2, 0.36, 0.65, 0.74), colors: [Brand.violet], line: .quiet, width: 1.1, opacity: 0.8
            ))
        }
        for device in dock.shown {
            // A device that looks on at a piece of work: a thread from its mark up to the card, or to the pile that it lies in.
            guard let watched = device.watches, let place = map.places.first(where: { $0.pile.contains(watched) }), let from = dock.top(of: device.id) else { continue }
            let seat = frame.seat(place.slot), origin = frame.origin(of: place.slot)
            let corner = CGPoint(x: place.slot.isRight ? origin.x + 22 * k : origin.x + (seat.width - 22) * k, y: origin.y + 216 * k)
            threads.append(SkyThread(
                id: "looks-\(device.id)", from: from, to: corner, bend: (0.235, 0.333, 0.68, 0.75),
                colors: [Brand.glacier], line: .quiet, width: 1.1, opacity: 0.85,
                label: device.watchedFile.isEmpty ? "looking on" : "watching \(device.watchedFile)", labelColor: Brand.glacier, standing: place.standing
            ))
        }
        return threads
    }

    static func short(_ text: String, to limit: Int = 46) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        guard line.count > limit else { return line }
        return line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The next thing the Personal Agent planned for itself: when, and what.
    private var nextUp: String? {
        let personal = model.world.personal
        guard let next = personal.next else {
            return personal.plans.first(where: \.isOn).map { "\($0.time) \($0.short.isEmpty ? $0.title : $0.short)" }
        }
        let time = model.clock.time(next), soon = model.clock.soon(next)
        let plan = personal.plans.first { $0.time == time && $0.isOn }
        let title = plan.map { $0.short.isEmpty ? $0.title : $0.short } ?? personal.nextTitle
        // Of what comes another day, that day says more than the time.
        return soon.hasSuffix(time) ? "\(time) \(title)" : "\(title) \(soon)".capitalizedFirst
    }

    // MARK: The parts

    private func pills(_ frame: SkyFrame, _ map: SkyMap) -> some View {
        let k = frame.scale, isRoomy = k > 0.86
        // What is planned next ends where the card at the upper left begins: of long words, the end is left out.
        let edge = map.places.contains { $0.slot == .upperLeft } ? frame.origin(of: .upperLeft).x + (frame.seat(.upperLeft).width + 14) * k : 28
        let room = max(120, (frame.fen.x - 23 * k - edge) / k)
        return ZStack(alignment: .topLeading) {
            if let next = nextUp {
                SkyPill(icon: "clock", light: .violet, title: next.trimmingCharacters(in: .whitespaces), note: isRoomy ? "it wakes itself" : "", room: room) {
                    model.tab = .fen
                    model.fenView = .mind
                    model.overlay = nil
                }
                .scaleEffect(k, anchor: .topTrailing)
                .frame(width: 1, alignment: .trailing)
                .offset(x: frame.fen.x - 23 * k, y: frame.y(104))
            }
            SkyPill(icon: "square.and.arrow.up", light: .glacier, title: "Shared", note: "") {
                model.tab = .files
                model.overlay = nil
            }
            .scaleEffect(k, anchor: .topLeading)
            .frame(width: 1, alignment: .leading)
            .offset(x: frame.fen.x + 62 * k, y: frame.y(104))
        }
        .animation(Motion.glide, value: nextUp != nil)
        .offset(x: lean.width * 5, y: lean.height * 5)
    }

    private func middle(_ frame: SkyFrame) -> some View {
        let personal = model.world.personal, k = frame.scale
        let leads = model.world.works.filter { $0.givenBy != nil && ($0.state.isWorking || $0.state.need != nil) }.count
        var words = [personal.isAwake ? "Awake" : "Asleep"]
        if leads > 0 { words.append("leads \(leads) piece\(leads == 1 ? "" : "s") of work") }
        if let next = model.world.personal.next { words.append("next up \(model.clock.then(next))") }
        return VStack(spacing: 0) {
            Orb(emoji: personal.emoji, size: 128, asleep: !personal.isAwake)
                .background { SkyHalo() }
            Text(personal.name).font(.ui(23, .bold)).tracking(-0.46).padding(.top, 12)
            Text(words.joined(separator: " · ")).font(.ui(12)).foregroundStyle(theme.text2).padding(.top, 3)
        }
        .fixedSize()
        .contentShape(Rectangle())
        .onTapGesture {
            model.openTalk()
            model.overlay = nil
        }
        .scaleEffect(k, anchor: .top)
        .frame(width: 1, height: 1, alignment: .top)
        .offset(x: frame.fen.x + lean.width * 6, y: frame.y(308) + lean.height * 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// The user's own light, alone on the horizon. Who they are is written under it, in the middle of their devices.
    private func you(_ frame: SkyFrame) -> some View {
        let isNight = theme.sky == .night
        return Image(systemName: "person").font(.system(size: 19, weight: .medium))
            .foregroundStyle(isNight ? Brand.onAurora : Color.white)
            .frame(width: 50, height: 50)
            .background(Circle().fill(LinearGradient(colors: isNight ? [.white, Color(hex: 0xCFE9FF)] : [Color(hex: 0x2A2F45), Color(hex: 0x141726)], startPoint: .top, endPoint: .bottom)))
            .background(Circle().fill(theme.ink.opacity(0.16)).padding(-4))
            .shadow(color: isNight ? Color.white.opacity(0.5) : Color(hex: 0x141726).opacity(0.4), radius: isNight ? 20 : 14, y: isNight ? 0 : 8)
            .scaleEffect(frame.scale, anchor: .top)
            .frame(width: 1, height: 1, alignment: .top)
            .offset(x: frame.you.x, y: frame.y(676))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension AppModel {
    /// Goes into a thing of the Sky: it becomes what the window shows.
    func enter(_ star: SkyMap.Star) {
        switch star {
        case .work(let id):
            open(id)
        case .computer:
            tab = .fen
            fenView = .computer
        }
        overlay = nil
    }
}

/// The light around the Personal Agent, which breathes.
private struct SkyHalo: View {
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Lights<HaloView>(isStill: stillSky || reduceMotion, isPaused: isResting) { $0.color = NSColor(Brand.violet.opacity(theme.glow)) }
            .frame(width: 430, height: 430)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A few words on a thread.
private struct ThreadLabel: View {
    let text: String
    let color: Color
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.ui(10.5, .semibold))
            .foregroundStyle(theme.text2)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.base.opacity(0.72)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(color.opacity(0.4), lineWidth: 1))
            .fixedSize()
    }
}

/// A small thing that floats in the Sky: what is planned, what is shared.
private struct SkyPill: View {
    let icon: String
    let light: Light
    let title: String
    var note = ""
    /// How wide it may get, where something is beside it. It ends at the right of that room.
    var room: CGFloat?
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let button = Button(action: action) {
            // With little room the note goes first, and then the end of the title.
            ViewThatFits(in: .horizontal) {
                words(note)
                words("")
            }
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .frame(height: 40)
            .glass(.pane, radius: 20, shadow: false)
            .overlay(Capsule().strokeBorder(light.color.opacity(0.4), lineWidth: 1))
            .shadow(color: light.color.opacity(0.4 * theme.glow), radius: 12, y: 10)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .help(title)
        if let room {
            button.frame(width: room, alignment: .trailing)
        } else {
            button.fixedSize()
        }
    }

    private func words(_ note: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.sky == .day ? theme.text : light.color)
                .frame(width: 24, height: 24)
                .background(Circle().fill(light.color.opacity(0.2)))
            Text(title).font(.ui(12.5, .semibold))
            if !note.isEmpty {
                Text(note).font(.ui(12.5, .medium)).foregroundStyle(theme.text3)
            }
        }
        .lineLimit(1)
    }
}

/// The top of the Sky: the day so far, and what to leave lit.
private struct SkyTop: View {
    @Binding var filter: SkyFilter
    let map: SkyMap
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            LightsRoom()
            VStack(alignment: .leading, spacing: 6) {
                Text("Sky").font(.ui(26, .bold)).tracking(-0.78)
                Text(model.clock.day(model.world.now)).font(.ui(12, .medium)).foregroundStyle(theme.text3)
            }
            .fixedSize()
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                dayline(bar: 210)
                dayline(bar: 110)
                dayline(bar: 0)
            }
            Spacer(minLength: 0)
            Segments(selection: $filter, options: [
                .init(value: .all, title: "All", badge: map.count(nil)),
                .init(value: .needsYou, title: "Needs you", badge: map.count(.needsYou), light: .ember),
                .init(value: .working, title: "Working", badge: map.count(.working), light: .green),
                .init(value: .done, title: "Done", badge: map.count(.done), light: .glacier),
            ])
            .fixedSize()
            Button {
                model.overlay = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text2)
                    .frame(width: 36, height: 36)
                    .glass(.control, radius: 18, shadow: false)
            }
            .buttonStyle(PressStyle())
            .keyboardShortcut(model.skyPile == nil ? .cancelAction : nil)
            .help("Back to the window")
            .accessibilityLabel("Close the Sky")
        }
    }

    /// Today as a line: how far it is, and when something happened or will.
    private func dayline(bar: CGFloat) -> some View {
        let clock = model.clock, personal = model.world.personal
        let now = clock.hours(model.world.now) / 24
        var marks = personal.wakes.filter { clock.isToday($0.time) }.map { clock.hours($0.time) / 24 }
        for plan in personal.plans where plan.isOn {
            let parts = plan.time.split(separator: ":").compactMap { Double($0) }
            if parts.count == 2 { marks.append((parts[0] + parts[1] / 60) / 24) }
        }
        return HStack(spacing: 10) {
            Image(systemName: "clock").font(.system(size: 12, weight: .medium))
            Text("Today")
            if bar > 0 {
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.ink.opacity(0.16)).frame(height: 3)
                    Capsule().fill(LinearGradient(colors: [Brand.violet, Brand.green], startPoint: .leading, endPoint: .trailing))
                        .frame(width: bar * now, height: 3)
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                        Capsule().fill(theme.ink.opacity(0.4)).frame(width: 1.5, height: 7).offset(x: bar * mark)
                    }
                    Circle().fill(.white).frame(width: 13, height: 13)
                        .overlay(Circle().stroke(Brand.green.opacity(0.35), lineWidth: 3).padding(-1.5))
                        .shadow(color: Brand.green.opacity(0.9), radius: 7)
                        .offset(x: bar * now - 6.5)
                }
                .frame(width: bar)
            }
            Text("\(clock.time(model.world.now)) · now").monospacedDigit()
        }
        .font(.ui(12, .semibold))
        .foregroundStyle(theme.text2)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .glass(.control, radius: 18, shadow: false)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today, \(clock.time(model.world.now)) now")
    }
}
