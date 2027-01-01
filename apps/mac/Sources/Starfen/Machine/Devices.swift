import StarfenKit
import SwiftUI

/// The devices that reach Starfen: each is a window in a wall of frosted glass, and all of them look at the same sky.
/// This Mac has the large one in the middle. A click shows a device, where it can be removed too.
struct DevicesPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let isAdding = model.invitation != nil || model.pairing != nil, isAlone = !model.world.devices.contains { !$0.isHere }
        ZStack(alignment: .topLeading) {
            DeviceWindows()
            // The words let the hand through to what is under them. Only the button takes a click.
            ZStack(alignment: .bottomTrailing) {
                PageHead(title: "Devices", about: isAlone ? "Only this Mac looks in so far." : "Click a window to see it, or to remove it.")
                    .allowsHitTesting(false)
                HStack(spacing: 8) {
                    // Only the owner's own Mac can let its browser in without a code to compare.
                    if model.isHere {
                        Button { model.perform(.openInBrowser) } label: { Label("Open in browser", systemImage: "globe") }
                            .buttonStyle(.star(.plain))
                            .help("Starfen in the browser of this Mac")
                    }
                    Button { model.perform(.invite(.cantManage)) } label: { Label("Add a device", systemImage: "plus") }
                        .buttonStyle(.star(.plain))
                        .opacity(isAdding ? 0 : 1)
                        .disabled(isAdding)
                        .animation(Motion.quick, value: isAdding)
                }
                .padding(.bottom, 22)
            }
            .padding(.horizontal, 24)
            .padding(.top, 52)
        }
        .onDisappear {
            model.pickedDevice = nil
            model.leavingDevice = nil
        }
    }
}

private func ink(_ red: Double, _ green: Double, _ blue: Double, _ much: Double = 1) -> Color {
    Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255, opacity: much)
}

// MARK: What the page keeps

/// Where everything is, for what the app knows now. Nothing on the page moves by itself: it is laid out anew when
/// something changes, and stays so.
final class DeviceScene {
    /// The page that is shown. A probe asks it where the windows are, since nothing else knows.
    static weak var shown: DeviceScene?

    /// How a line under a window is said: plainly, as one that asks to come in, or as one that would go.
    enum Tone: Equatable { case plain, asks, goes }

    /// What is written under a window.
    struct Words: Equatable {
        var title = ""
        var state = ""
        var may = ""
        /// Whether a green light stands before how it is.
        var isOn = false
        var isLarge = false
        var tone = Tone.plain
    }

    /// What the windows are laid out for. Another layout is only made when this changes.
    private struct Laid: Equatable {
        var members: [DeviceWall.Member]
        var here: DeviceWall.Member
        var slot: DeviceWall.Member?
        var area: DeviceWall.Area
    }

    /// What makes another picture of the page: who is there, and what is open.
    private struct Marks: Equatable {
        var ids: [String]
        var picked, asked, guest: String?
        var isAdding: Bool
    }

    private(set) var wall = DeviceWall()
    /// Where the page begins in the window, from the window's top left.
    var origin = CGPoint.zero
    private(set) var known: [String: Device] = [:]
    private(set) var words: [String: Words] = [:]
    /// How much the words of each are seen, how much frost its glass has, and whose blind is down.
    private(set) var dim: [String: Double] = [:]
    private(set) var frost: [String: Double] = [:]
    private(set) var closed: Set<String> = []
    private(set) var over, picked, asked: String?
    private(set) var isAdding = false
    /// Counts up when what is there changes: the picture of before gives way to the one of now.
    private(set) var version = 0
    /// Counts the devices that came in while the page was open, and names the last of them.
    private(set) var arrivals = 0
    private(set) var arrived: String?
    private var laid: Laid?
    private var marks: Marks?
    private var widths: [String: Double] = [:]

    private func width(_ text: String, _ size: Double, _ weight: NSFont.Weight) -> Double {
        let key = "\(size)|\(weight.rawValue)|\(text)"
        if let width = widths[key] { return width }
        let width = Double(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).size().width).rounded(.up)
        widths[key] = width
        return width
    }

    /// How the page is, in a line for a probe: who is where, and what is open.
    func told() -> String {
        let all = wall.panes.map { one in "\(known[one.id]?.name ?? one.id) \(Int(one.x)),\(Int(one.y)) \(Int(one.wide))×\(Int(one.high))" }
        return "picked \(picked ?? "-") · asked \(asked ?? "-") · picture \(version) · came in \(arrivals) · \(all.joined(separator: ", "))"
    }

    /// The window under a point that a click can take. While a device is added, none can.
    func hit(_ point: CGPoint) -> String? {
        guard let id = wall.hit(x: point.x, y: point.y), let pane = wall.pane(id) else { return nil }
        return pane.kind == .here || isAdding ? nil : id
    }

    /// Lays everything out for what the app knows now. Each comes to rest at once, and stays there.
    func lay(in size: CGSize, model: AppModel, over: String?) {
        let all = model.world.devices, devices = all.filter { !$0.isHere }, home = all.first(where: \.isHere)
        let isAdding = model.invitation != nil || model.pairing != nil, isMany = devices.count > 6
        known = Dictionary(devices.map { ($0.id, $0) }) { first, _ in first }
        // A device that asks to come in is answered first: nothing else is open beside it.
        let picked = model.pairing != nil ? nil : model.pickedDevice.flatMap { known[$0] == nil ? nil : $0 }
        let asked = model.pairing != nil ? nil : model.leavingDevice.flatMap { known[$0] == nil ? nil : $0 }
        let along = Set(asked.map { all.letIn(by: $0).map(\.id) } ?? []), front = asked ?? picked

        var words: [String: Words] = [:]
        let here = home?.id ?? "here"
        words[here] = Words(title: home?.name ?? model.home, state: "this Mac", isOn: true, isLarge: true)
        for device in devices {
            let goes = along.contains(device.id)
            words[device.id] = Words(
                title: device.name, state: goes ? "goes with it" : device.isConnected ? "connected" : device.note, may: device.may,
                isOn: device.isConnected && !goes, tone: goes ? .goes : .plain
            )
        }
        // The outline of the next window is there while one is added, and when nobody is in yet.
        if isAdding || devices.isEmpty {
            words[DeviceWall.slot] = model.pairing.map { Words(title: "“\($0.name)”", state: "wants in", tone: .asks) } ?? Words(title: isAdding ? "New device" : "Add a device")
        }
        func wide(_ id: String) -> Double {
            guard let said = words[id] else { return 0 }
            let title = width(said.title, said.isLarge ? 14.5 : isMany ? 12.5 : 13, .semibold)
            let state = said.state.isEmpty ? 0 : width(said.state, 11.5, said.tone == .plain ? .regular : .semibold) + (said.isOn ? 11 : 0)
            return max(title, state, isMany || said.may.isEmpty ? 0 : width(said.may, 11.5, .regular)) + 4
        }
        let kinds: [Device.Kind: DeviceWall.Kind] = [.mac: .mac, .phone: .phone, .tablet: .tablet, .script: .script]
        let now = Laid(
            members: devices.map { DeviceWall.Member(id: $0.id, kind: kinds[$0.kind] ?? .mac, leader: $0.addedBy, words: wide($0.id)) },
            here: DeviceWall.Member(id: here, kind: .here, words: wide(here)),
            slot: words[DeviceWall.slot] == nil ? nil : DeviceWall.Member(id: DeviceWall.slot, kind: .slot, words: wide(DeviceWall.slot)),
            // While one is added, its card has the right of the page.
            area: DeviceWall.Area(
                left: 24, right: max(260, Double(size.width) - 24 - (isAdding ? Double(DeviceCard.width) + 26 : 0)), top: 104,
                bottom: max(300, Double(size.height) - 26), middle: Double(size.height) / 2 + 14
            )
        )
        if now != laid {
            wall.lay(now.members, here: now.here, slot: now.slot, in: now.area)
            // Beside the card there may be too little room for all. Then only this Mac and the new one are shown.
            if isAdding, wall.scale < 0.7 { wall.lay([], here: now.here, slot: now.slot, in: now.area) }
            laid = now
        }

        // What isn't spoken of steps back, the longer away the more frost, and the blind is down on what would go.
        (dim, frost) = ([:], [:])
        for device in devices {
            dim[device.id] = isAdding || (front != nil && device.id != front && !along.contains(device.id)) ? 0.34 : 1
            frost[device.id] = device.isConnected ? 0 : min(1, 0.06 + 0.94 * pow(min(1, max(0, device.away) / 30), 0.62))
        }
        closed = asked.map { along.union([$0]) } ?? []
        self.words = words
        (self.picked, self.asked, self.isAdding) = (picked, asked, isAdding)
        self.over = over.flatMap { id in wall.pane(id) == nil ? nil : id }

        let seen = Marks(ids: devices.map(\.id), picked: picked, asked: asked, guest: model.pairing?.id, isAdding: isAdding)
        if seen != marks {
            if let marks, let new = seen.ids.first(where: { !marks.ids.contains($0) }) { (arrivals, arrived) = (arrivals + 1, new) }
            if marks != nil { version += 1 }
            marks = seen
        }
    }

    /// What the picture is drawn from.
    var shot: DeviceShot {
        DeviceShot(wall: wall, words: words, dim: dim, frost: frost, closed: closed, over: over, picked: picked, isAdding: isAdding)
    }
}

/// All that the picture of the devices is drawn from. Two that are alike need no second drawing.
struct DeviceShot: Equatable {
    var wall: DeviceWall
    var words: [String: DeviceScene.Words]
    var dim, frost: [String: Double]
    var closed: Set<String>
    var over, picked: String?
    var isAdding: Bool
}

/// The picture of the sky that the windows show their part of. It is painted once for the day and once for the night.
enum WallPicture {
    private static var kept: [Bool: CGImage] = [:]
    /// As wide as 2.2 of its heights: light has no edges to keep sharp, so it is painted small and stretched.
    static let wide = 1584, high = 720

    static func of(isNight: Bool) async -> CGImage? {
        if let image = kept[isNight] { return image }
        let (wide, high) = (wide, high)
        let bytes = await Task.detached(priority: .userInitiated) { WallSky.picture(wide: wide, high: high, isNight: isNight) }.value
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let image = CGImage(
            width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wide * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
        kept[isNight] = image
        return image
    }
}

// MARK: The page

/// The wall with this Mac's window in the middle, and a window for each device beside it. It stands still: a change
/// of what is there lets the old picture give way to the new one, and that is all that moves.
private struct DeviceWindows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var scene = DeviceScene()
    /// The one under the pointer.
    @State private var over: String?
    @State private var cardHigh: CGFloat = 260
    @State private var sky: CGImage?

    /// What the page hears of: all that the server or the user can change about it.
    private struct Heard: Equatable {
        var devices: [String]
        var picked, leaving, invitation, pairing: String?
    }

    var body: some View {
        let devices = model.world.devices.filter { !$0.isHere }, isNight = theme.sky == .night
        GeometryReader { geometry in
            let size = geometry.size
            let _ = scene.origin = geometry.frame(in: .global).origin
            let _ = scene.lay(in: size, model: model, over: over)
            let sheet = card(in: size)
            ZStack(alignment: .topLeading) {
                DevicePicture(shot: scene.shot, sky: sky, isNight: isNight)
                    .equatable()
                    .accessibilityChildren {
                        ForEach(devices) { device in
                            Button("\(device.name), \(device.note), \(device.may)") { model.pickedDevice = device.id }
                        }
                    }
                    .id("\(scene.version) \(sky == nil)")
                    .transition(.opacity)
                // The hand: a click on a window, and the pointer over one. It stays while the pictures under it change.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { clicked(at: $0.location) })
                    .onContinuousHover { phase in
                        let now: String? = if case .active(let point) = phase { scene.hit(point) } else { nil }
                        if now != over { over = now }
                    }
                    .pointerStyle(over == nil ? nil : .link)
                if scene.arrivals > 0, let pane = scene.arrived.flatMap(scene.wall.pane) {
                    Arrival(pane: pane, isNight: isNight).id(scene.arrivals)
                }
                if let sheet {
                    DeviceCard(kind: sheet.kind, isTight: size.height < 690)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { cardHigh = $0 }
                        .position(sheet.at)
                        .transition(.opacity.combined(with: .offset(x: sheet.from.x, y: sheet.from.y)))
                }
            }
            .animation(Motion.glide, value: sheet?.kind.name)
            .animation(Motion.glide, value: scene.version)
            .animation(Motion.glide, value: sky == nil)
        }
        .onChange(of: Heard(devices: devices.map(\.id), picked: model.pickedDevice, leaving: model.leavingDevice, invitation: model.invitation?.id, pairing: model.pairing?.id)) { was, now in
            // What is gone can be neither looked at nor asked about.
            if let picked = model.pickedDevice, !now.devices.contains(picked) { model.pickedDevice = nil }
            if let leaving = model.leavingDevice, !now.devices.contains(leaving) { model.leavingDevice = nil }
            // One thing at a time: who begins to add a device turns away from the one that was open, and the other way round.
            if (now.invitation != nil && was.invitation == nil) || (now.pairing != nil && was.pairing == nil) {
                model.pickedDevice = nil
                model.leavingDevice = nil
            } else if now.invitation != nil, now.pairing == nil, (now.picked != nil && was.picked == nil) || (now.leaving != nil && was.leaving == nil) {
                model.perform(.cancelInvite)
            }
        }
        // The trackpad taps when a window opens for one that came in.
        .onChange(of: scene.arrivals) { Thump.play(0.6) }
        .task(id: isNight) { sky = await WallPicture.of(isNight: isNight) }
        .onAppear { DeviceScene.shown = scene }
    }

    /// A click shows a device, or lets a new one in. Beside everything it closes what is open, and so keeps the one that was asked about.
    private func clicked(at point: CGPoint) {
        guard let id = scene.hit(point) else {
            model.pickedDevice = nil
            model.leavingDevice = nil
            return
        }
        if id == DeviceWall.slot { return model.perform(.invite(.cantManage)) }
        model.leavingDevice = nil
        model.pickedDevice = model.pickedDevice == id ? nil : id
    }

    /// What the card says, where it stands, and where it comes from. One about a window stands above or beside it, where
    /// it covers the least of the windows. While a device is let in, the card has the right of the page.
    private func card(in size: CGSize) -> (kind: DeviceCard.Kind, at: CGPoint, from: CGPoint)? {
        let high = Double(cardHigh), wide = Double(DeviceCard.width), top = 92.0, low = max(top + high, Double(size.height) - 16)
        let aside = (at: CGPoint(x: Double(size.width) - 22 - wide / 2, y: min(top + high / 2, low - high / 2)), from: CGPoint(x: 16, y: 0))
        if let pairing = model.pairing { return (.checks(pairing), aside.at, aside.from) }
        var kind: DeviceCard.Kind?, about: DeviceWall.Pane?
        if let id = scene.asked, let device = scene.known[id] {
            (kind, about) = (.asks(device, with: model.world.devices.letIn(by: id).map(\.name)), scene.wall.pane(id))
        } else if let id = scene.picked, let device = scene.known[id] {
            (kind, about) = (.shows(device, by: device.addedBy.flatMap { by in model.world.devices.first { $0.id == by }?.name }), scene.wall.pane(id))
        } else if let invitation = model.invitation {
            return (.adds(invitation), aside.at, aside.from)
        }
        guard let kind, let about else { return nil }
        let room = max(about.wide, about.footWide) / 2, side = about.x > Double(size.width) / 2 ? -1.0 : 1.0
        func framed(_ x: Double, _ y: Double) -> CGRect {
            CGRect(x: min(max(x - wide / 2, 16), max(16, Double(size.width) - 16 - wide)), y: min(max(y - high / 2, top), max(top, low - high)), width: wide, height: high)
        }
        // How much of the windows a place would cover. Its own window counts most: the card is about it.
        func covered(_ frame: CGRect) -> Double {
            scene.wall.panes.reduce(0) { sum, one in
                let half = max(one.wide, one.footWide) / 2
                let both = frame.intersection(CGRect(x: one.x - half - 6, y: one.top - 6, width: half * 2 + 12, height: one.base - one.top + 12))
                return sum + (both.isNull ? 0 : Double(both.width * both.height) * (one.id == about.id ? 50 : 1))
            }
        }
        var places = [0.0, -40, 40, -80, 80, -120, 120].map { (framed(about.x + $0, about.top - 14 - high / 2), CGPoint(x: 0, y: 10)) }
        for way in [side, -side] { places.append((framed(about.x + way * (room + 18 + wide / 2), about.y), CGPoint(x: -14 * way, y: 0))) }
        guard let best = places.enumerated().min(by: { covered($0.element.0) + Double($0.offset) < covered($1.element.0) + Double($1.offset) })?.element else { return nil }
        return (kind, CGPoint(x: best.0.midX, y: best.0.midY), best.1)
    }
}

/// A light around a window, once, when its device has come in.
private struct Arrival: View {
    let pane: DeviceWall.Pane
    let isNight: Bool
    @State private var isOut = false

    var body: some View {
        RoundedRectangle(cornerRadius: pane.corner, style: .continuous)
            .strokeBorder(isNight ? Color.white.opacity(0.75) : ink(104, 90, 214, 0.65), lineWidth: 1.4)
            .frame(width: pane.wide, height: pane.high)
            .scaleEffect(isOut ? 1.34 : 1)
            .opacity(isOut ? 0 : 1)
            .position(x: pane.x, y: pane.y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { withAnimation(.easeOut(duration: 0.9)) { isOut = true } }
    }
}

// MARK: The drawing

/// The same chance every time for the same name: frost grows the same way on a window whenever it is drawn.
private struct Chance {
    private var state: UInt64

    init(_ name: String) {
        state = name.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double((state >> 33) & 0xFFFFFF) / Double(0x1000000)
    }
}

/// The wall and the windows in it, as one picture that stands still. Each window shows its part of the same sky.
private struct DevicePicture: View, Equatable {
    let shot: DeviceShot
    let sky: CGImage?
    let isNight: Bool
    @Environment(\.theme) private var theme

    static func == (one: DevicePicture, other: DevicePicture) -> Bool { one.shot == other.shot && one.sky === other.sky && one.isNight == other.isNight }

    var body: some View { Canvas { context, size in draw(&context, in: size) } }

    /// The glass of one window, with the foot that a computer stands on, and without the notch that a phone has.
    private func glass(_ pane: DeviceWall.Pane, more: Double = 0) -> Path {
        let frame = CGRect(x: pane.left - more, y: pane.top - more, width: pane.wide + more * 2, height: pane.high + more * 2)
        var path = Path(roundedRect: frame, cornerRadius: min(pane.corner + more, min(frame.width, frame.height) / 2), style: .continuous)
        if pane.kind == .phone {
            let size = pane.wide / 52
            path = path.subtracting(Path(roundedRect: CGRect(x: pane.x - 8 * size, y: pane.top + 6.4 * size, width: 16 * size, height: 5.2 * size), cornerRadius: 2.6 * size))
        }
        if pane.footWide > 0 {
            path.addPath(Path(roundedRect: CGRect(x: pane.x - pane.footWide / 2, y: pane.footY - pane.footHigh / 2, width: pane.footWide, height: pane.footHigh), cornerRadius: pane.footCorner))
        }
        return path
    }

    /// The opening between a device and the one that let it in. Where it meets their glass, the corners are round.
    private func opening(_ way: DeviceWall.Way) -> Path {
        let half = way.half, round = min(7, (way.right - way.left - 24) / 2 - 0.5)
        var path = Path(roundedRect: CGRect(x: way.left - half, y: way.y - half, width: way.right - way.left + half * 2, height: half * 2), cornerRadius: half)
        guard round > 1 else { return path }
        for (edge, side) in [(way.left + 12, 1.0), (way.right - 12, -1.0)] {
            for up in [-1.0, 1.0] {
                let middle = CGPoint(x: edge + side * round, y: way.y + up * (half + round))
                let corner = CGRect(x: min(edge, middle.x), y: min(way.y + up * half, middle.y), width: round, height: round)
                path = path.union(Path(corner).subtracting(Path(ellipseIn: CGRect(x: middle.x - round, y: middle.y - round, width: round * 2, height: round * 2))))
            }
        }
        return path
    }

    private func draw(_ context: inout GraphicsContext, in size: CGSize) {
        let panes = shot.wall.panes, open = panes.filter { $0.kind != .slot }
        // The wall's own color: frost, a blind and a script's sign are made of it.
        let pane = isNight ? ink(16, 19, 38) : ink(246, 247, 253)
        func grown(_ one: DeviceWall.Pane) -> Double { one.id == shot.over || one.id == shot.picked ? 1.2 : 0 }
        var cut = Path()
        for one in open { cut.addPath(glass(one, more: grown(one))) }
        for way in shot.wall.ways { cut = cut.union(opening(way)) }

        // The light of the sky falls on the wall around each window, less so through frost.
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: isNight ? 13 : 10))
            for one in open {
                let much = (isNight ? 0.36 : 0.26) * (1 - (shot.frost[one.id] ?? 0) * 0.8)
                layer.fill(glass(one), with: .color((isNight ? ink(96, 128, 255) : ink(112, 118, 214)).opacity(much)))
            }
        }

        var inside = context
        inside.clip(to: cut)
        if let sky {
            // The same sky for all of them: each shows the part that lies behind it.
            let much = max(1, (Double(size.width) + 230) / (Double(size.height) * 2.2))
            inside.draw(Image(decorative: sky, scale: 1), in: CGRect(x: -230, y: 0, width: Double(size.height) * 2.2 * much, height: Double(size.height) * much))
        } else {
            let plain = isNight ? [ink(4, 6, 13), ink(8, 13, 27)] : [ink(153, 189, 255), ink(255, 214, 230)]
            inside.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: plain), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
        if isNight {
            var stars = Chance("stars")
            for _ in 0..<Int(size.width * size.height / 2600) {
                let at = CGPoint(x: stars.next() * size.width, y: stars.next() * size.height), radius = 0.3 + stars.next() * 0.8
                inside.fill(Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(0.2 + stars.next() * 0.6)))
            }
        }

        // The opening belongs to the one that was let in: it closes with it, slat for slat.
        for way in shot.wall.ways where shot.closed.contains(way.to) {
            guard let kin = shot.wall.pane(way.to) else { continue }
            var own = inside
            own.clip(to: opening(way))
            blind(&own, CGRect(x: way.left - way.half, y: kin.top - 2, width: way.right - way.left + way.half * 2, height: kin.high + 4), hasRail: false)
        }
        for one in open {
            var own = inside
            own.clip(to: glass(one, more: grown(one)))
            let frost = shot.frost[one.id] ?? 0
            if frost > 0.003 { ice(&own, one, frost, pane, ways: shot.wall.ways.filter { $0.from == one.id || $0.to == one.id }) }
            if one.kind == .script { sign(&own, one, pane) }
            if shot.closed.contains(one.id) { blind(&own, CGRect(x: one.left - 2, y: one.top - 2, width: one.wide + 4, height: one.high + 4), hasRail: true) }
        }

        // The cut is deep: its upper edges shade what is behind them, and its lower ones catch the light.
        inside.drawLayer { layer in
            layer.addFilter(.blur(radius: 4))
            layer.fill(cut.subtracting(cut.offsetBy(dx: 5, dy: 8)), with: .color(.black.opacity(isNight ? 0.46 : 0.22)))
        }
        inside.fill(cut.subtracting(cut.offsetBy(dx: -1.3, dy: -1.6)), with: .color(.white.opacity(isNight ? 0.36 : 0.85)))
        // A hairline where the wall ends.
        context.stroke(cut, with: .color(.white.opacity(isNight ? 0.22 : 0.75)), lineWidth: 1)

        // The outline of the next window, and of one that asks to come in.
        if let slot = panes.first(where: { $0.kind == .slot }) {
            let isHot = shot.isAdding || shot.over == slot.id, line = isHot ? theme.text(.violet) : theme.text3
            let frame = Path(roundedRect: CGRect(x: slot.left, y: slot.top, width: slot.wide, height: slot.high), cornerRadius: slot.corner, style: .continuous)
            context.stroke(frame, with: .color(line), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [5, 5]))
            if shot.words[slot.id]?.tone != .asks {
                let arm = slot.wide * 0.085
                for (x, y) in [(arm, 0.0), (0.0, arm)] {
                    let stroke = Path { $0.move(to: CGPoint(x: slot.x - x, y: slot.y - y)); $0.addLine(to: CGPoint(x: slot.x + x, y: slot.y + y)) }
                    context.stroke(stroke, with: .color(isHot ? line : theme.text2), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                }
            }
        }

        // What is written under each.
        for one in panes {
            guard let words = shot.words[one.id], !words.title.isEmpty else { continue }
            var written = context
            written.opacity = shot.dim[one.id] ?? 1
            let isSlot = one.kind == .slot, isHot = isSlot && (shot.isAdding || shot.over == one.id)
            let title = Text(words.title).font(.ui(words.isLarge ? 14.5 : shot.wall.isMany ? 12.5 : 13, isSlot && words.tone != .asks ? .medium : .semibold))
            written.draw(written.resolve(title.foregroundStyle(isHot && words.tone != .asks ? theme.text(.violet) : isSlot && words.tone != .asks ? theme.text2 : theme.text)), at: CGPoint(x: one.x, y: one.base + 19))
            var line = one.base + 36.0
            if !words.state.isEmpty {
                let tone: Color = switch words.tone {
                case .plain: theme.text3
                case .asks: theme.text(.violet)
                case .goes: theme.text(.flare)
                }
                let state = written.resolve(Text(words.state).font(.ui(11.5, words.tone == .plain ? .regular : .semibold)).foregroundStyle(tone))
                let wide = state.measure(in: CGSize(width: 600, height: 40)).width, light = words.isOn ? 11.0 : 0
                if words.isOn {
                    written.fill(Path(ellipseIn: CGRect(x: one.x - (wide + light) / 2, y: line - 2.5, width: 6, height: 6)), with: .color(isNight ? Brand.green : ink(26, 201, 127)))
                }
                written.draw(state, at: CGPoint(x: one.x + light / 2, y: line))
                line += 15.5
            }
            // With many of them, what one may do is only told under the pointer.
            if !words.may.isEmpty, !shot.wall.isMany || shot.over == one.id || shot.picked == one.id {
                written.draw(written.resolve(Text(words.may).font(.ui(11.5)).foregroundStyle(theme.text3)), at: CGPoint(x: one.x, y: line))
            }
        }
    }

    /// Frost grows in from the edge, the longer nobody looked through, and not evenly. It keeps away from an opening.
    private func ice(_ context: inout GraphicsContext, _ one: DeviceWall.Pane, _ frost: Double, _ pane: Color, ways: [DeviceWall.Way]) {
        let deep = min(one.wide, one.high) / 2, creep = max(0, deep * pow(frost, 1.2) * 1.5 - (1 - frost) * 4)
        let shape = glass(one)
        var chance = Chance(one.id)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 5 + creep * 0.3))
            layer.stroke(shape, with: .color(pane.opacity(0.84)), lineWidth: max(4, (creep + 3) * 2))
            for _ in 0..<Int(10 + (one.wide + one.high) / 16) {
                let along = chance.next(), far = creep * (0.7 + chance.next() * 0.6), size = 5 + chance.next() * (5 + creep * 0.6)
                let spot: CGPoint = switch Int(chance.next() * 4) {
                case 0: CGPoint(x: one.left + along * one.wide, y: one.top + far)
                case 1: CGPoint(x: one.left + along * one.wide, y: one.bottom - far)
                case 2: CGPoint(x: one.left + far, y: one.top + along * one.high)
                default: CGPoint(x: one.right - far, y: one.top + along * one.high)
                }
                layer.fill(Path(ellipseIn: CGRect(x: spot.x - size, y: spot.y - size, width: size * 2, height: size * 2)), with: .color(pane.opacity(0.34)))
            }
            layer.blendMode = .destinationOut
            for way in ways {
                let reach = creep + 18, isLeft = (way.left + way.right) / 2 < one.x
                let frame = CGRect(x: isLeft ? one.left - 6 : one.right + 6 - reach, y: way.y - way.half - 3, width: reach, height: way.half * 2 + 6)
                layer.fill(Path(roundedRect: frame, cornerRadius: way.half), with: .color(.black))
            }
        }
    }

    /// A script's sign, left standing in the glass.
    private func sign(_ context: inout GraphicsContext, _ one: DeviceWall.Pane, _ pane: Color) {
        let size = one.high / 72, at = CGPoint(x: one.left + 16 * size, y: one.top + 17 * size)
        let path = Path {
            $0.move(to: CGPoint(x: at.x, y: at.y - 5 * size))
            $0.addLine(to: CGPoint(x: at.x + 5.5 * size, y: at.y))
            $0.addLine(to: CGPoint(x: at.x, y: at.y + 5 * size))
            $0.move(to: CGPoint(x: at.x + 10 * size, y: at.y + 5 * size))
            $0.addLine(to: CGPoint(x: at.x + 18 * size, y: at.y + 5 * size))
        }
        context.stroke(path, with: .color(pane.opacity(0.92)), style: StrokeStyle(lineWidth: 3 * size, lineCap: .round, lineJoin: .round))
    }

    /// A blind, all the way down: its slats, each lighter at its top, and the rail it ends in.
    private func blind(_ context: inout GraphicsContext, _ frame: CGRect, hasRail: Bool) {
        let cloth = isNight ? (30.0, 34.0, 56.0) : (248.0, 248.0, 253.0)
        func tone(_ lit: Double) -> Color { ink(cloth.0 * lit, cloth.1 * lit, cloth.2 * lit) }
        var low = frame.maxY
        while low > frame.minY {
            let slats = Gradient(stops: [.init(color: tone(1), location: 0), .init(color: tone(0.91), location: 0.84), .init(color: tone(0.8), location: 1)])
            context.fill(Path(CGRect(x: frame.minX, y: low - 7.5, width: frame.width, height: 7.5)), with: .linearGradient(slats, startPoint: CGPoint(x: 0, y: low - 7.5), endPoint: CGPoint(x: 0, y: low)))
            low -= 7.5
        }
        if hasRail {
            context.fill(Path(CGRect(x: frame.minX, y: frame.maxY - 6, width: frame.width, height: 6)), with: .color(isNight ? ink(77, 87, 128) : ink(204, 209, 230)))
        }
    }
}

// MARK: The card

/// The sheet of glass beside a thing: what is asked there, and what can be done.
private struct DeviceCard: View {
    static let width: CGFloat = 332

    enum Kind: Equatable {
        case adds(Invitation)
        case checks(PairingRequest)
        case shows(Device, by: String?)
        case asks(Device, with: [String])

        /// What it is about, so that another one takes its place and the same one only changes.
        var name: String {
            switch self {
            case .adds: "adds"
            case .checks(let pairing): "checks \(pairing.id)"
            case .shows(let device, _): "shows \(device.id)"
            case .asks(let device, _): "asks \(device.id)"
            }
        }
    }

    let kind: Kind
    /// Whether the page is low: then the code to scan is smaller.
    var isTight = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch kind {
            case .adds(let invitation): Adds(invitation: invitation, isTight: isTight).transition(.swaps)
            case .checks(let pairing): Checks(pairing: pairing).transition(.swaps)
            case .shows(let device, let by): Shows(device: device, by: by).id(device.id).transition(.swaps)
            case .asks(let device, let along): Asks(device: device, along: along).id(device.id).transition(.swaps)
            }
        }
        .padding(.init(top: 22, leading: 22, bottom: 18, trailing: 22))
        .frame(width: Self.width, alignment: .leading)
        .glass(.solid, radius: 28)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture {}
        .animation(Motion.fold, value: kind.name)
        // The card that adds a device asks which way only while there are two, and makes room for that.
        .animation(Motion.fold, value: model.world.machine.ways)
    }
}

/// What a card begins with: what it is about, and a line on it.
struct CardHead: View {
    let title: String
    let about: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui(18, .semibold)).tracking(-0.3).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            if !about.isEmpty { Text(about).font(.ui(13)).foregroundStyle(theme.text2).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// What is known of something, row by row: what it is at the left, and how it is at the right.
private struct CardRows: View {
    let rows: [(String, String)]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            theme.edge.frame(height: 1)
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(row.0).font(.ui(13)).foregroundStyle(theme.text3).fixedSize()
                    Spacer(minLength: 0)
                    Text(row.1).font(.ui(13, .semibold)).multilineTextAlignment(.trailing).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                theme.edge.frame(height: 1)
            }
        }
        .padding(.top, 16)
    }
}

/// A new device: a code to scan or to type, and what it may do once it is in. Another choice is another code.
private struct Adds: View {
    let invitation: Invitation
    let isTight: Bool
    @State private var chosen: DeviceScope?
    /// The way that was chosen a moment ago, until the code for it is there.
    @State private var chosenWay: Way?
    /// What was copied a moment ago: the code, or the link.
    @State private var copied: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(Motion.quick) { copied = text }
    }

    var body: some View {
        let now = chosen ?? invitation.scope, all = DeviceScope.allCases, isNight = theme.sky == .night
        let machine = model.world.machine, ways = machine.ways, by = chosenWay ?? invitation.way(on: machine)
        CardHead(title: "Add a device", about: "Scan it, or type the code there.")
        // Where it comes in is only a question while this Mac is reached both ways. Another way is another code too.
        if ways.count > 1 {
            Segments(selection: Binding { by ?? .anywhere } set: { way in
                chosenWay = way
                model.perform(.invite(now, by: way))
            }, options: [.init(value: Way.anywhere, title: "From anywhere"), .init(value: Way.nearby, title: "On this network")], height: 30)
                .fixedSize()
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
                .transition(.swaps)
        } else if invitation.isOnlyHere {
            // With no way on, the code leads to the computer itself, and no other device gets there.
            VStack(alignment: .leading, spacing: 3) {
                Text("No way to reach \(model.home) is on, so the code only works \(model.isHere ? "here" : "there").").font(.ui(12)).foregroundStyle(theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Turn one on in \(SettingsTab.mac.title)") {
                    model.perform(.cancelInvite)
                    withAnimation(Motion.quick) { model.settingsTab = .mac }
                }
                .buttonStyle(.plain).font(.ui(12.5, .semibold)).foregroundStyle(theme.text(.violet))
                .pointerStyle(.link)
            }
            .padding(.top, 12)
            .transition(.swaps)
        }
        QRCode(text: invitation.link).frame(width: isTight ? 112 : 136, height: isTight ? 112 : 136)
            .id(invitation.link)
            .transition(.opacity)
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white))
            .shadow(color: ink(30, 38, 100, 0.16), radius: 12, y: 8)
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .animation(Motion.quick, value: invitation.link)
        // The code to type. A click copies it.
        Button { copy(invitation.code) } label: {
            HStack(spacing: 8) {
                Text(invitation.code).font(.code(13.5, .semibold)).foregroundStyle(theme.text(.glacier)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Text(copied == invitation.code ? "Copied" : "Copy").font(.ui(12, .semibold)).foregroundStyle(copied == invitation.code ? theme.text(.green) : theme.text3).fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.ink.opacity(0.055)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .pointerStyle(.link)
        .help("It works once, for \(invitation.minutes) minutes")
        .accessibilityLabel("Copy the code \(invitation.code)")
        .padding(.top, 16)
        // The three ways, in a tray. Only the plate under the chosen one moves.
        VStack(spacing: 0) {
            ForEach(all, id: \.self) { way in
                Button {
                    guard way != now else { return }
                    chosen = way
                    model.perform(.invite(way, by: ways.count > 1 ? by : nil))
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(way.title).font(.ui(13.5, .semibold))
                            Text(way.about).font(.ui(12)).foregroundStyle(theme.text3)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text(.violet))
                            .opacity(way == now ? 1 : 0)
                            .scaleEffect(way == now ? 1 : 0.5)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(way == now ? .isSelected : [])
            }
        }
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(isNight ? 0.14 : 0.95))
                .shadow(color: ink(20, 24, 60, 0.13), radius: 2.5, y: 1)
                .frame(height: 52)
                .offset(y: CGFloat(all.firstIndex(of: now) ?? 0) * 52)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(theme.ink.opacity(0.055)))
        .padding(.top, 10)
        .animation(Motion.quick, value: now)
        HStack(spacing: 8) {
            Button(copied == invitation.link ? "Copied" : "Copy link") { copy(invitation.link) }
                .buttonStyle(.plain).font(.ui(12.5, .semibold)).foregroundStyle(theme.text(.violet))
                .pointerStyle(.link)
                .help("For another Mac: paste it where Starfen asks for the address")
            Spacer(minLength: 0)
            Button("Cancel") { model.perform(.cancelInvite) }.buttonStyle(.star(.plain, size: .roomy)).fixedSize()
        }
        .padding(.top, 18)
        // It says so for a moment. Another code was never copied.
        .task(id: copied) {
            guard copied != nil, (try? await Task.sleep(for: .seconds(1.8))) != nil else { return }
            withAnimation(Motion.quick) { copied = nil }
        }
        .onChange(of: invitation.scope) { chosen = nil }
        .onChange(of: invitation.link) { chosenWay = nil }
        .onChange(of: ways) {
            // A way came on, or the one of this code went off: another code leads where a device gets in now. Not while one asks with this code.
            let leadsNowhere = invitation.way(on: machine) == nil && !(ways.isEmpty && invitation.isOnlyHere)
            if leadsNowhere, model.pairing == nil { model.perform(.invite(now)) }
        }
    }
}

/// The device shows a number. Only if it is the same here, it is the one that scanned the code.
private struct Checks: View {
    let pairing: PairingRequest
    @State private var failed = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        CardHead(title: "Let “\(pairing.name)” in?", about: "Only if it shows the same number.")
        HStack(spacing: 8) {
            ForEach(Array(pairing.code.enumerated()), id: \.offset) { _, digit in
                Text(String(digit)).font(.round(28, .bold))
                    .frame(width: 42, height: 52)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.ink.opacity(0.06)))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The number \(pairing.code.map(String.init).joined(separator: " "))")
        if !pairing.may.isEmpty { CardRows(rows: [("May do", pairing.may)]) }
        if failed {
            Text("That wasn’t you, so nothing was allowed.").font(.ui(12)).foregroundStyle(theme.text(.flare)).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .transition(.swaps)
        }
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Not mine") { model.perform(.denyPairing(pairing.id)) }.buttonStyle(.star(.plain, size: .roomy)).fixedSize()
            Button(action: allow) { Label("Allow", systemImage: "touchid") }.buttonStyle(.star(.go, size: .roomy)).fixedSize()
        }
        .padding(.top, 18)
        .animation(Motion.quick, value: failed)
    }

    /// Only the one who owns this Mac lets a device in: the system asks for a finger, or the password.
    private func allow() {
        failed = false
        Task {
            if await Owner.confirms("let “\(pairing.name)” reach Starfen on \(model.home)") {
                model.perform(.allowPairing(pairing.id))
            } else {
                failed = true
            }
        }
    }
}

/// One device, looked at: how it is, what it may do, and who let it in.
private struct Shows: View {
    let device: Device
    let by: String?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let since = device.since.map { ("Since", $0.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US")))) }
        CardHead(title: device.name, about: [device.note, device.system].filter { !$0.isEmpty }.joined(separator: " · "))
        CardRows(rows: [device.may.isEmpty ? nil : ("May do", device.may), by.map { ("Added by", $0) }, since].compactMap { $0 })
        HStack(spacing: 8) {
            Button("Remove…") {
                model.pickedDevice = nil
                model.leavingDevice = device.id
            }
            .buttonStyle(.plain).font(.ui(12.5, .semibold)).foregroundStyle(theme.text(.flare))
            .pointerStyle(.link)
            Spacer(minLength: 0)
            Button("Done") { model.pickedDevice = nil }.buttonStyle(.star(.plain, size: .roomy)).fixedSize()
        }
        .padding(.top, 18)
    }
}

/// Before a device goes: only the yes removes it, and the way back is as large as the yes.
private struct Asks: View {
    let device: Device
    /// Those that came in through it, by name. They go with it.
    let along: [String]
    @State private var isGoing = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        CardHead(title: "Remove \(device.name)?", about: device.isAsking ? "This app is out at once." : "It needs a new code to come back.")
        if !along.isEmpty {
            Text("\(along.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) \(along.count > 1 ? "go" : "goes") too.").font(.ui(13)).foregroundStyle(theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        HStack(spacing: 8) {
            Button("Keep") { model.leavingDevice = nil }.buttonStyle(.star(.plain, size: .roomy, wide: true))
            Button(along.count > 1 ? "Remove all \(along.count + 1)" : along.count == 1 ? "Remove both" : "Remove", action: remove)
                .buttonStyle(.star(.danger, size: .roomy, wide: true))
        }
        .disabled(isGoing)
        .padding(.top, 18)
    }

    private func remove() {
        isGoing = true
        model.perform(.removeDevice(device.id))
        Task {
            // It is still there after a while: then it didn't work, and may be tried again.
            try? await Task.sleep(for: .seconds(4))
            isGoing = false
        }
    }
}
