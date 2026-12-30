import StarfenKit
import SwiftUI

/// Where the devices are: in a row of glass under the horizon that bends along it, with the user's own place in its middle.
nonisolated struct SkyDock {
    enum What {
        case device(Device)
        /// So many devices that found no room in the window.
        case more(Int)
        case add
    }

    struct Mark: Identifiable {
        var id: String
        var what: What
        /// Its middle, and how large it is now.
        var at: CGPoint
        var size: CGFloat
    }

    let frame: SkyFrame
    /// The devices that have a place, with those first that are here now, and how many have none.
    let shown: [Device]
    let more: Int
    /// How large a mark is at rest, and how far the user's own words reach from the middle.
    let size: CGFloat
    let core: CGFloat

    private var k: CGFloat { frame.scale }
    private var middle: CGFloat { frame.size.width / 2 }
    private var gap: CGFloat { 9 * k }
    /// How high the glass is.
    var high: CGFloat { size + 15 * k }

    /// - Parameter words: how wide the user's own words are, in the design's measures.
    init(frame: SkyFrame, devices: [Device], words: CGFloat) {
        self.frame = frame
        let k = frame.scale
        core = min(max(38, words / 2 + 6), 110) * k
        // Whoever is here now is nearest to the user.
        let ordered = devices.filter(\.isConnected) + devices.filter { !$0.isConnected }
        let wanted = Self.size(for: ordered.count) * k
        // A place is for adding a device. If they don't all fit, another one says how many there are besides.
        if ordered.count + 1 <= 2 * Self.room(in: frame, size: wanted, core: core) {
            shown = ordered
            more = 0
            size = wanted
        } else {
            let least = Self.size(for: .max) * k, places = max(0, 2 * Self.room(in: frame, size: least, core: core) - 2)
            shown = Array(ordered.prefix(places))
            more = ordered.count - shown.count
            size = least
        }
    }

    /// The more devices, the smaller their marks.
    private static func size(for count: Int) -> CGFloat { count <= 4 ? 36 : count <= 8 ? 33 : 29 }

    /// How many marks a side holds before the row leaves the window, with room for them to grow under the pointer.
    private static func room(in frame: SkyFrame, size: CGFloat, core: CGFloat) -> Int {
        let k = frame.scale, middle = frame.size.width / 2, high = size + 15 * k
        var count = 0
        while count < 40 {
            let end = middle + core + 12 * k + CGFloat(count + 1) * (size + 9 * k) + size
            let bottom = frame.you.y + 37 * k + high + frame.ground(at: end) - frame.ground(at: middle)
            if end > frame.size.width - 12 || bottom > frame.size.height - 6 { break }
            count += 1
        }
        return count
    }

    /// The middle of the glass at a place of the window: it keeps its distance from the horizon.
    func line(at place: CGFloat) -> CGFloat {
        frame.you.y + 37 * k + high / 2 + frame.ground(at: place) - frame.ground(at: middle)
    }

    /// How much the marks grow for a pointer: all the way on the glass, and less the farther it is above or below.
    private func nearness(of pointer: CGPoint) -> CGFloat {
        let from = line(at: pointer.x), far = max(0, abs(pointer.y - from) - high / 2 - 8 * k)
        let part = max(0, 1 - far / (46 * k))
        return part * part * (3 - 2 * part)
    }

    /// The marks from the middle outwards, by turns to the left and to the right. Near the pointer they grow, as in the Mac's Dock.
    func marks(near pointer: CGPoint? = nil) -> [Mark] {
        var sides: [[(String, What)]] = [[], []]
        for (index, device) in shown.enumerated() { sides[index % 2].append((device.id, .device(device))) }
        if more > 0 { sides[0].append(("more", .more(more))) }
        sides[1].append(("add", .add))
        let pull = pointer.map(nearness) ?? 0
        var marks: [Mark] = []
        for (side, way) in zip(sides, [CGFloat(-1), 1]) {
            var edge = middle + way * (core + 12 * k)
            for (index, one) in side.enumerated() {
                let rest = middle + way * (core + 12 * k + CGFloat(index) * (size + gap) + size / 2)
                var grown = size
                if let pointer, pull > 0 { grown *= 1 + 0.6 * pull * exp(-pow((rest - pointer.x) / (54 * k), 2)) }
                let place = edge + way * grown / 2
                // They stand on the same line, and grow upwards from it.
                marks.append(Mark(id: one.0, what: one.1, at: CGPoint(x: place, y: line(at: place) + size / 2 - grown / 2), size: grown))
                edge += way * (grown + gap)
            }
        }
        return marks
    }

    /// From where to where the glass goes for these marks.
    func ends(of marks: [Mark]) -> ClosedRange<CGFloat> {
        let left = marks.map { $0.at.x - $0.size / 2 }.min() ?? middle, right = marks.map { $0.at.x + $0.size / 2 }.max() ?? middle
        return (min(left, middle - core) - gap)...(max(right, middle + core) + gap)
    }

    /// The room that the glass takes between those ends. It is highest in the middle, and lowest where it ends.
    func room(of ends: ClosedRange<CGFloat>) -> CGRect {
        let half = high / 2, top = line(at: middle) - half
        let bottom = max(line(at: ends.lowerBound + half), line(at: ends.upperBound - half)) + half
        return CGRect(x: ends.lowerBound, y: top, width: ends.upperBound - ends.lowerBound, height: bottom - top)
    }

    /// Where a thread leaves a device that looks on at something.
    func top(of device: String) -> CGPoint? {
        marks().first { $0.id == device }.map { CGPoint(x: $0.at.x, y: $0.at.y - $0.size / 2 - 3 * k) }
    }
}

/// The glass of the row: as high everywhere, round at its ends, and bent as the horizon is.
nonisolated struct DockBand: InsettableShape {
    var left: CGFloat
    var right: CGFloat
    let dock: SkyDock
    /// Where in the Sky the room is that it is drawn in.
    let origin: CGPoint
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(left, right) }
        set { (left, right) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let half = dock.high / 2, from = left + half, to = max(from + 1, right - half)
        let point = { (place: CGFloat) in CGPoint(x: place - origin.x, y: dock.line(at: place) - origin.y) }
        var middle = Path()
        middle.move(to: point(from))
        for place in stride(from: from + 6, to: to, by: 6) { middle.addLine(to: point(place)) }
        middle.addLine(to: point(to))
        return middle.strokedPath(StrokeStyle(lineWidth: max(1, dock.high - 2 * inset), lineCap: .round, lineJoin: .round))
    }

    func inset(by amount: CGFloat) -> DockBand {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// The devices under the horizon, each a mark in a ring. Who is here now has a green light.
struct SkyDockRow: View {
    let dock: SkyDock
    /// Where the pointer is in the Sky, if the marks may grow for it.
    let pointer: CGPoint?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var hovered: String?
    /// Whose name was written last. It stays written while it fades.
    @State private var named: String?

    var body: some View {
        let marks = dock.marks(near: pointer), ends = dock.ends(of: marks), k = dock.frame.scale
        let machine = model.world.machine, room = dock.room(of: ends)
        let band = DockBand(left: ends.lowerBound, right: ends.upperBound, dock: dock, origin: room.origin)
        ZStack(alignment: .topLeading) {
            // The glass is only as large as the row. A click on it between two marks is not one beside everything.
            Color.clear
                .frame(width: room.width, height: room.height)
                .glass(.control, in: band)
                .contentShape(band)
                .onTapGesture {}
                .offset(x: room.minX, y: room.minY)
            VStack(spacing: 1) {
                Text("You").font(.ui(12, .semibold))
                Text("at \(machine.name)").font(.ui(11)).foregroundStyle(theme.text3).truncationMode(.middle)
            }
            .lineLimit(1)
            .frame(width: 2 * dock.core / k)
            .scaleEffect(k)
            .position(x: dock.frame.size.width / 2, y: dock.line(at: dock.frame.size.width / 2))
            .accessibilityElement(children: .combine)
            ForEach(marks) { mark in
                DockMark(mark: mark, isHovered: hovered == mark.id) { enter(mark.what) }
                    .onHover { over in
                        hovered = over ? mark.id : (hovered == mark.id ? nil : hovered)
                        if over { named = mark.id }
                    }
                    .position(mark.at)
                    .zIndex(hovered == mark.id ? 1 : 0)
            }
            if let mark = marks.first(where: { $0.id == named }) {
                DockLabel(mark: mark)
                    .opacity(hovered == nil ? 0 : 1)
                    .animation(Motion.hover, value: hovered == nil)
                    .scaleEffect(k, anchor: .bottom)
                    .frame(width: 1, height: 1, alignment: .bottom)
                    .position(x: min(max(mark.at.x, 110 * k), dock.frame.size.width - 110 * k), y: mark.at.y - mark.size / 2 - 9 * k)
                    .allowsHitTesting(false)
                    .zIndex(2)
            }
        }
        // The marks follow the pointer at once. All else about them glides.
        .animation(nil, value: pointer)
        .animation(Motion.glide, value: dock.shown.map(\.id))
    }

    private func enter(_ what: SkyDock.What) {
        switch what {
        case .device(let device):
            model.pickedDevice = device.id
            model.overlay = .machine
        case .more:
            model.overlay = .machine
        case .add:
            model.overlay = .machine
            model.perform(.invite(.cantManage))
        }
    }
}

/// One mark of the row. It hops once when its device comes to be here.
private struct DockMark: View {
    let mark: SkyDock.Mark
    let isHovered: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0

    private var device: Device? {
        if case .device(let device) = mark.what { return device }
        return nil
    }

    var body: some View {
        let size = mark.size, isHere = device?.isConnected == true
        Button(action: action) {
            ring(size)
                .frame(width: size, height: size)
                .overlay(alignment: .topTrailing) {
                    if isHere {
                        let dot = min(9, size * 0.26)
                        Circle().fill(Brand.green)
                            .frame(width: dot, height: dot)
                            .background(Circle().fill(theme.base).padding(-1.5))
                            .shadow(color: Brand.green.opacity(theme.glow), radius: 3)
                            .offset(x: -size * 0.02, y: size * 0.02)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .keyframeAnimator(initialValue: CGFloat(0), trigger: hops) { view, rise in
            view.offset(y: rise)
        } keyframes: { _ in
            CubicKeyframe(-18, duration: 0.24)
            CubicKeyframe(0, duration: 0.24)
            CubicKeyframe(-7, duration: 0.2)
            CubicKeyframe(0, duration: 0.18)
        }
        .onChange(of: isHere) { _, here in
            if here, !stillSky, !reduceMotion { hops += 1 }
        }
        .animation(Motion.quick, value: isHere)
        .accessibilityLabel(words)
    }

    @ViewBuilder private func ring(_ size: CGFloat) -> some View {
        switch mark.what {
        case .device(let device):
            let tone = device.kind == .script ? Brand.violet : Brand.glacier
            Image(systemName: device.kind.symbol).font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(theme.text)
                .frame(width: size, height: size)
                .background(Circle().fill(theme.lit))
                .overlay(Circle().strokeBorder(device.isConnected ? tone.opacity(0.6) : theme.ink.opacity(0.2), lineWidth: 1))
                .shadow(color: theme.shadow.opacity(0.5), radius: 4, y: 3)
                .opacity(device.isConnected || isHovered ? 1 : 0.46)
        case .more(let count):
            Text("+\(count)").font(.ui(size * 0.34, .semibold)).monospacedDigit()
                .foregroundStyle(theme.text2)
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(theme.ink.opacity(0.22), lineWidth: 1.5))
        case .add:
            Image(systemName: "plus").font(.system(size: size * 0.36, weight: .medium))
                .foregroundStyle(isHovered ? Brand.violet : theme.text3)
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(isHovered ? Brand.violet.opacity(0.7) : theme.ink.opacity(0.22), lineWidth: 1.5))
        }
    }

    private var words: String {
        switch mark.what {
        case .device(let device): "\(device.name), \(device.dockNote)"
        case .more(let count): "\(count) more devices"
        case .add: "Add a device"
        }
    }
}

/// Who a mark is, written over it while the pointer is there.
private struct DockLabel: View {
    let mark: SkyDock.Mark
    @Environment(\.theme) private var theme

    private var lines: (String, String) {
        switch mark.what {
        case .device(let device): (device.name, device.dockNote)
        case .more(let count): ("\(count) more device\(count == 1 ? "" : "s")", "in Devices")
        case .add: ("Add a device", "")
        }
    }

    var body: some View {
        VStack(spacing: 1) {
            Text(lines.0).font(.ui(11.5, .semibold)).foregroundStyle(theme.text2)
            if !lines.1.isEmpty {
                Text(lines.1).font(.ui(10.5, .medium)).foregroundStyle(theme.text3)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 11)
        .padding(.top, 5)
        .padding(.bottom, 6)
        .glass(.solid, radius: 11)
        .fixedSize()
    }
}

extension Device {
    /// What it may see and whether it is here, in a few words.
    var dockNote: String {
        var sees = files.isEmpty ? may.lowercased() : files
        if files == "everything" { sees = "sees everything" }
        let here = isAsking ? "this Mac" : isConnected ? "here now" : note
        return [sees, here].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
