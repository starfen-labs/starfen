import StarfenKit
import SwiftUI

/// The Personal Agent's own computer: watch it work there, and take over at any time. Its screen has the
/// page. Its settings lie over it as a sheet when they are asked for.
struct FenComputer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var asksOff = false

    var body: some View {
        ZStack { page }.animation(Motion.fold, value: model.world.computer == nil)
    }

    @ViewBuilder private var page: some View {
        if let computer = model.world.computer {
            VStack(spacing: 12) {
                head(computer)
                VStack(spacing: 12) {
                    ComputerScreen(computer: computer)
                    if computer.isOn, computer.turn == .user || (computer.handover != nil && !model.putOff.contains(computer.id)) {
                        HandoverBar(computer: computer)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                // The screen is as large as its picture lets it be: what is left over stays empty below it.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .animation(Motion.fold, value: computer.turn)
                .animation(Motion.fold, value: computer.power)
            }
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 20)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
            .confirmationDialog("Turn off \(computer.name)?", isPresented: $asksOff) {
                Button("Turn Off") { model.perform(.computerPower(on: false)) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("What is open there is closed. Its files stay, and it comes on again when \(model.world.personal.name) needs it.")
            }
            .transition(.swaps)
        } else {
            NoComputer().transition(.swaps)
        }
    }

    private func head(_ computer: Computer) -> some View {
        let told = [Self.told(computer.power), computer.system, computer.isOn ? computer.doing : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(computer.name).font(.ui(17, .semibold)).tracking(-0.25).lineLimit(1)
                    PowerDot(power: computer.power)
                }
                Text(told)
                    .font(.ui(12)).foregroundStyle(theme.text3).lineLimit(1)
                    .contentTransition(.opacity)
            }
            .layoutPriority(-1)
            Spacer(minLength: 8)
            TurnSwitch(computer: computer).fixedSize()
            Button {
                if computer.isOn { asksOff = true } else { model.perform(.computerPower(on: true)) }
            } label: {
                CapsuleControl(square: true) {
                    Image(systemName: "power").font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(computer.isOn ? theme.text(.green) : theme.text2)
                }
            }
            .buttonStyle(PressStyle())
            .disabled(computer.isBusy)
            .opacity(computer.isBusy ? 0.45 : 1)
            .help(computer.isOn ? "Turn its computer off. Its files stay." : "Turn its computer on")
            .accessibilityLabel(computer.isOn ? "Turn off" : "Turn on")
            // One that is only on its way to the server has nothing to set yet.
            tool("gearshape", "Settings of this computer") { model.overlay = .computer }
                .located(by: model.computerGear)
                .disabled(computer.id.isEmpty)
                .help("Its size, its folders, its copies, and the machine")
        }
        .animation(Motion.quick, value: computer.power)
        .animation(Motion.quick, value: told)
    }

    /// The power of a computer in a word or two, for the line under its name.
    static func told(_ power: Computer.Power) -> String {
        switch power {
        case .off: "Off"
        case .preparing: "Getting ready"
        case .starting: "Starting"
        case .on: "On"
        case .stopping: "Shutting down"
        case .failed: "Didn’t start"
        }
    }

    private func tool(_ symbol: String, _ name: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CapsuleControl(square: true) {
                Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(isOn ? theme.text : theme.text2)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// It has no computer: what one is for, how large it should be, and the one button that has it made. Whether it may
/// set one up by itself is said here too, and can be taken back.
private struct NoComputer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// What the user chose here. Nil as long as they leave it as it is offered.
    @State private var size: ComputerSize?

    var body: some View {
        GeometryReader { room in
            // In a window with little room, all of it is reached by scrolling.
            ScrollView {
                VStack(spacing: 0) {
                    Text(uses ? "No computer of its own yet" : "No computer").font(.ui(24, .bold)).tracking(-0.5)
                        .contentTransition(.opacity)
                    Text(uses ? "With one, \(name) can use the web and programs without touching \(model.home)." : "\(name) works without one, so it can’t browse or run programs itself. With one it can, without touching \(model.home).")
                        .font(.ui(13.5)).foregroundStyle(theme.text2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                    if let offer = model.world.machine.offer {
                        ComputerChooser(offer: offer, size: Binding { size ?? offer.new } set: { size = $0 })
                            .padding(18)
                            .frame(maxWidth: 540)
                            .glass(.sheet, radius: 22)
                            .padding(.top, 24)
                        Button("Set it up") { model.perform(.makeComputer(size ?? offer.new)) }
                            .buttonStyle(.star(.go, size: .grand))
                            .padding(.top, 20)
                        Text(uses ? "Ready in a few minutes, while you go on. Otherwise \(name) sets it up when it needs one." : "Ready in a few minutes, while you go on.")
                            .font(.ui(12)).foregroundStyle(theme.text3)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                        if uses {
                            Button("No computer") { model.perform(.setTrust(scope: Scope.computer, .off)) }
                                .buttonStyle(.star(.quiet))
                                .help("\(name) gets no tools for one, and never sets one up")
                                .padding(.top, 6)
                                .transition(.unfolds)
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: room.size.height)
                .animation(Motion.fold, value: uses)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
        }
    }

    private var name: String { model.world.personal.name }
    /// Whether it may have one. If not, the button that has one made lets it again.
    private var uses: Bool { model.world.personal.usesComputer }
}

/// Whose turn it is: there is one pointer, and the server says who has it.
struct TurnSwitch: View {
    let computer: Computer
    @Environment(AppModel.self) private var model

    var body: some View {
        let personal = model.world.personal
        Segments(selection: Binding { computer.turn } set: { model.perform($0 == .user ? .takeOver : .giveBack) }, options: [
            .init(value: .agent, title: "\(personal.name)’s turn", icon: AnyView(Orb(emoji: personal.emoji, size: 18))),
            .init(value: .user, title: "Your turn", icon: AnyView(Image(systemName: "cursorarrow").font(.system(size: 12, weight: .medium))), light: .ember),
        ])
        .disabled(!computer.isOn)
        .opacity(computer.isOn ? 1 : 0.5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Whose turn it is")
    }
}

/// What the computer shows, and on it what the agent can press.
struct ComputerScreen: View {
    let computer: Computer
    /// Whether it has glass of its own around it. On a sheet of glass it has none.
    var isFramed = true
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// The screen itself, where the server shows it live. Without one there is a picture now and then.
    @State private var live = ScreenSession()
    @State private var saysTurn = false
    @Environment(\.isPicture) private var isPicture
    @Environment(\.isInFront) private var isInFront

    var body: some View {
        let isUser = computer.turn == .user
        // The frame has the shape of the picture, so there are no dark bands around it.
        let picture = model.screen ?? model.art["computer"]
        let isLive = computer.isOn && live.isLive && live.size.width > 0
        let shape = isLive ? live.size.width / max(1, live.size.height) : picture.map { $0.size.width / max(1, $0.size.height) } ?? 1.6
        // What it showed last stays while it goes off, and is gone once it is off.
        let shown = computer.isOn || computer.power == .stopping ? picture : nil
        let isWaking = computer.power == .starting || computer.power == .preparing || (computer.isOn && shown == nil)
        // What lies on the dark glass takes its room, and gives it none: words that wrap would make it small.
        DarkScreen()
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    if isLive {
                        // The screen itself: it is watched as it changes, and used with the mouse and the keys.
                        LiveScreenView(session: live, isUserTurn: isUser) { model.perform(.takeOver) }
                            .overlay { marks(isUser: isUser).allowsHitTesting(false) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    } else if let shown {
                        Image(nsImage: shown)
                            .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            // As it goes off, what it showed loses its color, goes out of focus, and into the dark.
                            .saturation(computer.isOn ? 1 : 0.12)
                            .blur(radius: computer.isOn ? 0 : 9, opaque: true)
                            .overlay(Color(hex: 0x090B12).opacity(computer.isOn ? 0 : 0.76))
                            .overlay { marks(isUser: isUser).opacity(computer.isOn ? 1 : 0) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture { if computer.isOn, !isUser { model.perform(.takeOver) } }
                            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.025)), removal: .opacity))
                    }
                    if !isLive, shown == nil || !computer.isOn {
                        PowerLook(computer: computer)
                            .background {
                                // The sky's light comes up in it while the computer wakes.
                                if isWaking { LivingLight(shape: Rectangle(), lights: [.green, .glacier], strength: 0.42, reach: 0.4).transition(.opacity) }
                            }
                            .transition(.opacity)
                    }
                    if computer.isOn {
                        HStack(spacing: 8) {
                            Image(systemName: "eye.slash").font(.system(size: 11, weight: .semibold))
                            Text("\(model.world.personal.name) sees nothing while it’s your turn")
                        }
                        .font(.ui(12, .semibold))
                        .foregroundStyle(Brand.ember)
                        .padding(.horizontal, 13)
                        .frame(height: 30)
                        .background(Capsule().fill(Color(hex: 0x05060A).opacity(0.82)))
                        .fixedSize()
                        .padding(.top, 12)
                        // It is said as the turn begins, and then gives the screen its room back.
                        .opacity(isUser && saysTurn ? 1 : 0)
                        .offset(y: isUser && saysTurn ? 0 : -50)
                        .allowsHitTesting(false)
                    }
                }
            }
        .aspectRatio(shape, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .modifier(ScreenFrame(isFramed: isFramed, isMine: computer.isOn && isUser))
        .animation(Motion.spring, value: isUser)
        .animation(Motion.spring, value: saysTurn)
        .animation(.easeInOut(duration: 0.55), value: computer.power)
        .animation(.easeOut(duration: 0.5), value: shown == nil)
        .animation(.easeOut(duration: 0.35), value: isLive)
        .task(id: isUser) {
            saysTurn = isUser
            guard isUser, !isPicture else { return }
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { saysTurn = false }
        }
        .task(id: "\(computer.id) \(computer.isOn) \(isInFront)") { await watch() }
        .accessibilityElement(children: computer.isOn ? .ignore : .contain)
        .accessibilityLabel(computer.isOn ? "The screen of \(computer.name): \(computer.page)" : "\(computer.name): \(FenComputer.told(computer.power))")
    }

    /// Keeps the live screen open while this is shown and the computer is on, and opens it again when it ends.
    private func watch() async {
        defer { live.stop() }
        guard computer.isOn, isInFront else { return }
        live.onStill = { [weak model] in model?.screen = $0 }
        // After something the screen sent made no sense, it is asked for the plain picture only.
        var plain = false
        var pause = 1.5
        while !Task.isCancelled {
            guard let line = model.source?.screen(of: computer.id) else { return }
            live.start(line, plain: plain)
            // Until it ends by itself: then a while is waited, as a screen that just came on isn't there at once.
            var wasLive = false
            while !Task.isCancelled, live.problem == nil {
                wasLive = wasLive || live.isLive
                try? await Task.sleep(for: .milliseconds(300), tolerance: .milliseconds(100))
            }
            plain = plain || live.isBroken
            // One that was there is tried again soon. One that never came is asked for less and less often.
            pause = wasLive ? 1.5 : min(pause * 1.6, 12)
            try? await Task.sleep(for: .seconds(pause))
        }
    }

    /// On the picture: what the agent can press, each with its number, and where its pointer is.
    private func marks(isUser: Bool) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                ForEach(computer.parts) { part in
                    if let spot = part.spot {
                        PartMark(number: part.number, isHot: computer.waitsAt == part.number)
                            .frame(width: size.width * spot.width, height: size.height * spot.height)
                            .offset(x: size.width * spot.x, y: size.height * spot.y)
                            // The same number may be on something else next. It doesn't fly there.
                            .id(part).transition(.opacity)
                    }
                }
                .opacity(isUser ? 0 : 1)
                .scaleEffect(isUser ? 0.96 : 1)
                if let pointer = computer.pointer {
                    HStack(alignment: .top, spacing: 2) {
                        Image(systemName: "cursorarrow").font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Brand.violet)
                            .shadow(color: .black.opacity(0.5), radius: 2, y: 2)
                        Text(model.world.personal.name).font(.ui(10.5, .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Brand.violet))
                            .padding(.top, 12)
                    }
                    .fixedSize()
                    .offset(x: size.width * pointer.x, y: size.height * pointer.y)
                    .opacity(isUser ? 0 : 1)
                    .offset(x: isUser ? 20 : 0, y: isUser ? 10 : 0)
                    .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: computer.parts)
            .animation(Motion.glide, value: computer.pointer)
        }
    }
}

/// What is around the screen: glass on its page, and on a sheet of glass only the rim that says whose turn it is.
private struct ScreenFrame: ViewModifier {
    let isFramed: Bool
    let isMine: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: isFramed ? 18 : 12, style: .continuous)
        if isFramed {
            content.padding(6).glass(.sheet, in: shape).overlay(shape.strokeBorder(Brand.ember.opacity(isMine ? 0.7 : 0), lineWidth: 1.5))
        } else {
            content.overlay(shape.strokeBorder(Brand.ember.opacity(isMine ? 0.85 : 0), lineWidth: 2))
        }
    }
}

/// A screen that shows nothing: dark glass.
private struct DarkScreen: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x151A29), Color(hex: 0x090B12)], startPoint: .top, endPoint: .bottom)
            // Dark glass still mirrors a little of the room.
            LinearGradient(colors: [.white.opacity(0.055), .white.opacity(0)], startPoint: .topLeading, endPoint: UnitPoint(x: 0.55, y: 0.62))
        }
    }
}

/// A computer that is off or on its way: the one button that turns it on, and how far it is.
private struct PowerLook: View {
    let computer: Computer
    @Environment(AppModel.self) private var model
    @State private var isOver = false

    private var canPress: Bool { computer.power == .off || computer.power == .failed }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                model.perform(.computerPower(on: true))
            } label: {
                VStack(spacing: 18) {
                    PowerDial(power: computer.power, progress: computer.progress, isOver: isOver && canPress)
                    Text(title)
                        .font(.ui(17, .semibold)).tracking(-0.2).foregroundStyle(.white.opacity(0.94))
                        .id(title)
                        .transition(.blurReplace)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.96))
            .disabled(!canPress)
            .onHover { isOver = $0 }
            Text(caption)
                .font(.ui(12.5)).lineSpacing(2.5).foregroundStyle(.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .id(caption)
                .transition(.blurReplace)
                // Room for two lines, whatever it says: the button stays where it is from one state to the next.
                .frame(maxWidth: 390, minHeight: 40, alignment: .top)
                .padding(.top, 7)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.arrive, value: computer.power)
    }

    private var title: String {
        switch computer.power {
        case .off: "Turn on"
        case .preparing: computer.doing.isEmpty ? "Getting ready" : computer.doing
        case .starting: "Starting…"
        case .on: "Almost there…"
        case .stopping: "Shutting down…"
        case .failed: "It didn’t start"
        }
    }

    private var caption: String {
        let name = model.world.personal.name
        switch computer.power {
        case .off: return "\(computer.name) is off. It also comes on by itself when \(name) needs it, with its files as they were."
        case .preparing: return "This is done once, and takes a few minutes."
        case .starting: return "Usually half a minute. Everything is where \(name) left it."
        case .on: return "It is on. Its screen comes in a moment."
        case .stopping: return "What is open is closed. Its files stay."
        case .failed:
            let why = computer.problem.isEmpty ? "Something went wrong on the way." : computer.problem
            return "\(why) Press to try again."
        }
    }
}

/// The round button of a computer's power, and around it how far the computer is on its way.
private struct PowerDial: View {
    let power: Computer.Power
    var progress: Double?
    var isOver = false
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isComing: Bool { power == .starting || power == .preparing || power == .on }

    /// How much of making it is done, once the server says a number above nothing. Until then nobody knows.
    private var part: Double? { power == .preparing ? MakingMark.part(of: progress) : nil }

    private var tint: Color {
        switch power {
        case .off: isOver ? Brand.green : .white
        case .preparing, .starting, .on: Brand.green
        case .stopping: Brand.glacier
        case .failed: Brand.ember
        }
    }

    var body: some View {
        let isLit = isOver || isComing
        ZStack {
            if power == .starting || power == .on { Ripple(light: .green).transition(.opacity) }
            Circle().fill(tint.opacity(isLit ? 0.17 : 0.07))
                .shadow(color: tint.opacity(isLit ? 0.55 : 0), radius: 26)
            ring
            glyph
        }
        .frame(width: 88, height: 88)
        .scaleEffect(isOver ? 1.05 : 1)
        .animation(Motion.spring, value: isOver)
        // With the first number, the arc that went round gives way softly to the ring that fills.
        .animation(Motion.quick, value: part != nil)
    }

    @ViewBuilder private var ring: some View {
        switch power {
        case .off:
            Circle().strokeBorder(isOver ? Brand.green.opacity(0.8) : .white.opacity(0.2), lineWidth: 1.5)
        case .preparing:
            Circle().strokeBorder(.white.opacity(0.14), lineWidth: 3)
            if let part {
                // How much of it is done is known: the ring fills as it goes, and glides to each new number.
                Circle().inset(by: 1.5).trim(from: 0, to: max(0.02, part))
                    .stroke(Brand.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.glide, value: part)
                    .transition(.opacity)
                // A soft light goes round it all the while: a long wait at one number doesn't look like a halt. A picture has none.
                if !stillSky, !reduceMotion {
                    LiveRim(shape: Circle(), lights: [.green, .glacier], pace: 2, width: 3).opacity(0.85).transition(.opacity)
                }
            } else {
                // Nobody knows how far it is yet: an arc goes round, and there is no zero that looks like a result.
                Lights<TurningView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
                    view.color = Light.green.layerColor()
                    (view.thick, view.inset) = (3, 1.5)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        case .starting, .on:
            Circle().strokeBorder(.white.opacity(0.1), lineWidth: 2.5)
            LiveRim(shape: Circle(), lights: [.green, .glacier], pace: 1.7, width: 2.5)
        case .stopping:
            Circle().strokeBorder(.white.opacity(0.1), lineWidth: 2)
            LiveRim(shape: Circle(), lights: [.glacier, .violet], pace: 0.8, width: 2)
        case .failed:
            Circle().strokeBorder(Brand.ember.opacity(isOver ? 1 : 0.7), lineWidth: 2)
        }
    }

    @ViewBuilder private var glyph: some View {
        if power == .failed {
            Image(systemName: "arrow.clockwise").font(.system(size: 26, weight: .medium)).foregroundStyle(Brand.ember)
        } else if let part {
            // It turns over to each new number. Without one, the sign of its power stays, as while it starts.
            Text(verbatim: "\(Int((part * 100).rounded()))%")
                .font(.round(19, .bold)).foregroundStyle(.white.opacity(0.92))
                .contentTransition(.numericText(value: part))
                .animation(Motion.quick, value: part)
        } else {
            Image(systemName: "power").font(.system(size: 30, weight: .regular))
                .foregroundStyle(power == .off && !isOver ? .white.opacity(0.86) : power == .stopping ? .white.opacity(0.55) : tint)
                .symbolEffect(.pulse, options: .repeating, isActive: isComing && !stillSky)
        }
    }
}

/// Rings that go out from a button, one after the other: something is coming.
private struct Ripple: View {
    var light: Light
    @State private var goes = false
    @Environment(\.stillSky) private var stillSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isStill = stillSky || reduceMotion
        ZStack {
            ForEach(0..<2, id: \.self) { index in
                let wide = isStill ? 1.3 + 0.4 * CGFloat(index) : goes ? 2.2 : 1
                Circle().strokeBorder(light.color, lineWidth: 1.5 / wide)
                    .scaleEffect(wide)
                    .opacity(isStill ? 0.3 - 0.14 * Double(index) : goes ? 0 : 0.6)
                    .animation(isStill ? nil : .easeOut(duration: 2.6).repeatForever(autoreverses: false).delay(1.3 * Double(index)), value: goes)
            }
        }
        .allowsHitTesting(false)
        .onAppear { goes = true }
    }
}

/// The light beside a computer's name: green while it is on, and going on and off while it is on its way.
struct PowerDot: View {
    let power: Computer.Power
    @State private var dims = false
    @Environment(\.stillSky) private var stillSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let light: Light? = switch power {
        case .off: nil
        case .failed: .ember
        case .stopping: .glacier
        case .preparing, .starting, .on: .green
        }
        let blinks = power != .on && power != .failed && !stillSky && !reduceMotion
        if let light {
            StatusDot(light: light, size: 7)
                .opacity(blinks && dims ? 0.25 : 1)
                .animation(blinks ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : nil, value: dims)
                .onAppear { dims = true }
                .transition(.opacity)
        }
    }
}

/// One thing that can be pressed, with the number that the agent says.
private struct PartMark: View {
    let number: Int
    let isHot: Bool

    var body: some View {
        let color = isHot ? Brand.ember : Brand.violet
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        shape.fill(color.opacity(isHot ? 0.12 : 0.1))
            .overlay(shape.strokeBorder(color, lineWidth: isHot ? 2 : 1.5))
            .shadow(color: color.opacity(isHot ? 0.8 : 0.6), radius: isHot ? 9 : 7)
            .overlay(alignment: .topLeading) {
                Text(verbatim: "\(number)")
                    .font(.round(10.5, .bold))
                    .foregroundStyle(isHot ? Brand.onAurora : .white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 22, minHeight: 18)
                    .background(Capsule().fill(color))
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                    .fixedSize()
                    .offset(x: -9, y: -10)
            }
    }
}

/// What the bar under the screen lies on: glass of its own, or a well in the sheet of glass that it is a part of.
private struct BarGround: ViewModifier {
    let isPlain: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if isPlain {
            content.background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.well))
        } else {
            content.glass(.sheet, radius: 18)
        }
    }
}

/// The agent stopped and asks the user in: a password never goes through the conversation.
struct HandoverBar: View {
    let computer: Computer
    /// Whether it lies on a sheet of glass, and so has none of its own.
    var isPlain = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        // Beside its sheet, the screen leaves too little room for the words and the buttons in one row.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                says
                HStack(spacing: 14) { answers }.turns(computer.turn, .swaps, alignment: .trailing)
            }
            .frame(minWidth: 480, idealWidth: 480, maxWidth: .infinity)
            VStack(alignment: .trailing, spacing: 10) {
                says
                HStack(spacing: 8) { answers }.turns(computer.turn, .swaps, alignment: .trailing)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 80)
        .modifier(BarGround(isPlain: isPlain))
    }

    private var says: some View {
        let isUser = computer.turn == .user
        let name = model.world.personal.name
        return HStack(spacing: 14) {
            Orb(emoji: model.world.personal.emoji, size: 40, asleep: isUser)
            VStack(alignment: .leading, spacing: 3) {
                Text(isUser ? "You have the pointer." : "“\(computer.handover ?? "")”")
                    .font(.ui(15, .semibold)).tracking(-0.15)
                Text(isUser
                    ? "\(name) stopped where it was, and sees nothing until you give the computer back."
                    : "What you type goes straight into this computer. It never passes through the conversation, and \(name) doesn’t write it down.")
                    .font(.ui(12.5)).lineSpacing(2.5).foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .turns(isUser, .swaps)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var answers: some View {
        if computer.turn == .user {
            Button {
                model.perform(.giveBack)
            } label: {
                HStack(spacing: 8) { Text("Give it back"); DarkKbd("⌘T") }
            }
            .buttonStyle(.star(.ask, size: .large))
        } else {
            Button("Not now") { withAnimation(Motion.fold) { _ = model.putOff.insert(computer.id) } }
                .buttonStyle(.star(.quiet, size: .large))
            Button {
                model.perform(.takeOver)
            } label: {
                HStack(spacing: 8) { Text("Take over"); DarkKbd("⌘T") }
            }
            .buttonStyle(.star(.ask, size: .large))
        }
    }
}
