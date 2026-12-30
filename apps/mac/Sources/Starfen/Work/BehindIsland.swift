import StarfenKit
import SwiftUI

/// Where the island of a piece of work has its place: in the head of its page, or of its column.
struct IslandPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Keeps the room in a head that the island takes there while it is small.
struct IslandRoom: View {
    let work: Work
    var gap: CGFloat = 0

    private var isEmpty: Bool { work.running.isEmpty && work.broken.isEmpty }

    var body: some View {
        IslandSign(work: work, isMould: true)
            .fixedSize()
            .frame(width: isEmpty ? 0 : nil, alignment: .trailing)
            .hidden()
            .anchorPreference(key: IslandPlace.self, value: .bounds) { $0 }
            .padding(.leading, isEmpty ? -gap : 0)
    }
}

extension View {
    /// What runs behind a piece of work floats over this, and grows out of its place in the head.
    func behindIsland(of work: Work, isColumn: Bool = false) -> some View {
        overlayPreferenceValue(IslandPlace.self) { place in
            GeometryReader { space in
                if let place { BehindIsland(work: work, isColumn: isColumn, place: space[place], room: space.size) }
            }
        }
    }
}

/// How the island looks while it is small: that something runs, and since when or how much. Helpers and commands are
/// counted apart. A red dot says that something stopped.
private struct IslandSign: View {
    let work: Work
    /// Only takes the room, and moves nothing.
    var isMould = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        // Only one alone tells since when, so only that follows the clock.
        let counts = work.behindCounts(now: work.running.count == 1 ? model.clock.now : .distantPast)
        HStack(spacing: 11) {
            ForEach(counts, id: \.isHelpers) { count in
                if count != counts.first { theme.edge.frame(width: 1, height: 14) }
                HStack(spacing: count.isHelpers ? 8 : 9) {
                    if isMould {
                        Color.clear.frame(width: count.isHelpers ? HelperSign.size : 13, height: 14)
                    } else if count.isHelpers {
                        HelperSign(agent: work.agent, name: model.agentName(for: work))
                    } else {
                        Equalizer()
                    }
                    Text(count.words).font(.round(12.5, .semibold)).monospacedDigit().foregroundStyle(theme.text).contentTransition(.numericText())
                }
            }
            if !work.broken.isEmpty { StatusDot(light: .flare, size: 7) }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 32)
    }
}

/// A helper's sign: its agent's own mark on a white disc, in a ring of which a part goes round while it works.
private struct HelperSign: View {
    enum Ring { case turns, done, waits, broken }

    static let size: CGFloat = 24
    let agent: String
    var name = ""
    var ring = Ring.turns
    @Environment(\.theme) private var theme
    @Environment(\.stillSky) private var stillSky
    @Environment(\.isResting) private var isResting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(.white).frame(width: 18, height: 18)
            // On white it is the mark for the day, under any sky.
            if let mark = AgentMarks.image(agent, isNight: false) {
                Image(nsImage: mark).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 11, height: 11)
            } else {
                Text(Monograms.letters(for: name.isEmpty ? agent : name)).font(.round(7.5, .bold)).foregroundStyle(Color.black.opacity(0.7))
            }
            switch ring {
            case .turns:
                Lights<TurningView>(isStill: stillSky || reduceMotion, isPaused: isResting) { view in
                    view.color = Light.violet.layerColor()
                    view.track = (theme.sky == .night ? NSColor.white : NSColor.black).withAlphaComponent(0.12).cgColor
                    (view.thick, view.inset) = (1.5, 0.75)
                }
                .transition(.opacity)
            case .done: Circle().strokeBorder(Light.green.color, lineWidth: 1.5).transition(.opacity)
            case .waits: Circle().strokeBorder(theme.ink.opacity(0.12), lineWidth: 1.5).transition(.opacity)
            case .broken: Circle().strokeBorder(Light.flare.color, lineWidth: 1.5).transition(.opacity)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .animation(Motion.quick, value: ring)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension SideTask {
    /// The ring of a helper, as it stands.
    fileprivate var ring: HelperSign.Ring {
        switch status {
        case .inProgress: .turns
        case .failed: .broken
        case .queued, .waiting, .scheduled: .waits
        }
    }
}

/// What runs behind a piece of work: a drop of glass that opens into a panel over the talk (⌘J), and is wider for a moment
/// when something stopped with an error.
private struct BehindIsland: View {
    private enum Form: Equatable {
        case sign, notice, panel
    }

    let work: Work
    let isColumn: Bool
    let place: CGRect
    let room: CGSize
    @Held private var isOpen: Bool
    @State private var picked: String?
    @State private var told: Told?
    /// The one that stopped and left no word, so there is little to show.
    @State private var silent: String?
    /// How wide the sign is right now: its time gets longer while nothing else changes.
    @State private var wide: CGFloat?
    /// Whether something was here since the island opened. Then it goes with the last one, and as it looked with that.
    @State private var hadSome = false
    /// A helper that left the list while somebody looked at it. It stays, as done, until that is closed.
    @State private var gone: SideTask?
    /// How high it is what a helper tells, once that is known.
    @State private var tall: CGFloat?
    /// The helper that the user ended: that one isn't done, it goes.
    @State private var ended: String?
    @Environment(AppModel.self) private var model
    @Environment(\.pagePlace) private var page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What stopped just now, and why as far as it said so.
    private struct Told: Equatable {
        let id: String
        let title: String
        let why: String
    }

    init(work: Work, isColumn: Bool, place: CGRect, room: CGSize) {
        (self.work, self.isColumn, self.place, self.room) = (work, isColumn, place, room)
        let id = work.id
        _isOpen = Held { $0.behindShown.contains(id) }
    }

    private var form: Form { isOpen && (gone != nil || !(work.background.isEmpty && hadSome)) ? .panel : told != nil ? .notice : .sign }
    private var isEmpty: Bool { work.running.isEmpty && work.broken.isEmpty }
    /// The one whose output is shown. A single one needs no list.
    private var shown: SideTask? { gone ?? Self.shown(in: work.background, picked: picked) }

    private static func shown(in tasks: [SideTask], picked: String?) -> SideTask? {
        tasks.first { $0.id == picked } ?? (tasks.count == 1 ? tasks[0] : nil)
    }
    private var command: String { model.world.agent(work.agent)?.resume(work.session, in: work.folder) ?? "" }
    /// In a column it goes to the edge once it is large.
    private var trailing: CGFloat { isColumn && form != .sign ? 10 : room.width - place.maxX }

    private var size: CGSize {
        let widest = max(120, room.width - trailing - 10)
        switch form {
        case .sign: return CGSize(width: wide ?? place.width, height: 32)
        case .notice: return CGSize(width: min(320, widest), height: 50)
        case .panel:
            let most = room.height - place.minY - 14
            // What a helper tells is as high as it is, up to a point: then it scrolls.
            if shown?.isHelper == true {
                let height = BehindPanel.head + min(max(tall ?? 96, 56), 420) + BehindPanel.foot
                return CGSize(width: min(HelperView.width, widest), height: max(120, min(height, most)))
            }
            let inside: CGFloat = shown.map { $0.id == silent ? 78 : 290 } ?? (work.background.isEmpty ? 48 : min(330, BehindPanel.height(of: work)))
            let height = BehindPanel.head + inside + (command.isEmpty ? 0 : BehindPanel.foot)
            // A list is short. What a program writes has long lines, and each of them stays one.
            return CGSize(width: min(shown != nil && shown?.id != silent ? 640 : 392, widest), height: max(120, min(height, most)))
        }
    }

    var body: some View {
        let form = form, size = size, radius: CGFloat = form == .panel ? 24 : form == .notice ? 25 : 16
        ZStack(alignment: .topTrailing) {
            if form != .sign || !isEmpty {
                ZStack(alignment: .topTrailing) {
                    switch form {
                    case .sign:
                        Button { set(true) } label: { IslandSign(work: work).fixedSize().contentShape(Capsule()) }
                            .buttonStyle(PressStyle())
                            .help("What runs behind this work (⌘J)")
                            .accessibilityLabel(work.broken.isEmpty ? "\(work.running.count) running behind this work" : "\(work.broken.count) stopped early behind this work")
                            .transition(.swaps)
                    case .notice:
                        if let told { notice(told).frame(width: size.width, height: size.height).transition(.swaps) }
                    case .panel:
                        BehindPanel(
                            work: work, shown: shown, isGone: gone != nil, width: size.width, command: command,
                            pick: { (picked, gone) = ($0, nil) }, silent: { silent = $0 }, tall: { tall = $0 }, ends: { ended = $0 }, close: { set(false) }
                        )
                            .frame(width: size.width, height: size.height, alignment: .top)
                            .background(ClosesOutside(isCovered: page.isBehind || model.overlay != nil || model.folderAsk != nil) { set(false) })
                            .transition(.swaps)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topTrailing)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .glass(form == .sign ? .control : .solid, radius: radius, shadow: form != .sign)
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.8, anchor: .topTrailing).combined(with: .opacity),
                    removal: .scale(scale: 0.4, anchor: .topTrailing).combined(with: .opacity)
                ))
            }
        }
        .background(alignment: .topTrailing) {
            IslandSign(work: work, isMould: true).fixedSize().hidden().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = $0 }
        }
        .padding(.top, place.minY)
        .padding(.trailing, trailing)
        .frame(width: room.width, height: room.height, alignment: .topTrailing)
        // It bounces only as it opens. On its way back from a wide panel that would squeeze the words for a moment.
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: form == .sign ? 1 : 0.8), value: [size.width, size.height, radius, trailing])
        .animation(Motion.fold, value: isEmpty)
        .animation(Motion.quick, value: picked)
        .animation(Motion.quick, value: gone?.id)
        .onChange(of: isOpen) { if isOpen { told = nil } else { (picked, gone, hadSome) = (nil, nil, !work.background.isEmpty) } }
        .onChange(of: work.background, initial: true) { before, now in
            let left = now.map(\.id)
            // A helper that somebody looks at doesn't go under their eyes: it stays, as it ended.
            if isOpen, gone == nil, let one = Self.shown(in: before, picked: picked), one.isHelper, one.status != .failed, one.id != ended, !left.contains(one.id) { gone = one }
            if let one = picked, !left.contains(one) { picked = nil }
            if !left.isEmpty { hadSome = true } else if !isOpen { hadSome = false } else if gone == nil { set(false) }
        }
        .onChange(of: shown?.id) { tall = nil }
        .onChange(of: work.broken.map(\.id)) { before, now in
            guard !isOpen, !page.isBehind, let new = work.broken.first(where: { !before.contains($0.id) && now.contains($0.id) }) else { return }
            Task { await tell(new) }
        }
    }

    private func set(_ isOpen: Bool) {
        if isOpen { model.behindShown.insert(work.id) } else { model.behindShown.remove(work.id) }
    }

    /// Says for a moment that one stopped, and why.
    private func tell(_ task: SideTask) async {
        let wrote = await model.source?.written(by: task.id, of: task.home ?? work.id, in: work.folder)?.output
        let one = Told(id: task.id, title: task.name, why: SideTask.reason(in: wrote ?? "") ?? "Stopped with an error")
        told = one
        try? await Task.sleep(for: .milliseconds(3600))
        if told == one { told = nil }
    }

    private func notice(_ told: Told) -> some View {
        Button {
            picked = told.id
            set(true)
        } label: {
            HStack(spacing: 11) {
                StatusDot(light: .flare, size: 7)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("\(told.title) stopped").font(.ui(13, .semibold))
                    Text(told.why).font(.ui(11.5)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 17)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .accessibilityLabel("\(told.title) stopped. \(told.why)")
    }
}

/// The island when it is open: what runs, or the end of what one of them wrote, and at the foot the way to go on in a terminal.
private struct BehindPanel: View {
    static let head: CGFloat = 46
    static let foot: CGFloat = 44
    let work: Work
    let shown: SideTask?
    /// The one that is shown left the list, and is done.
    let isGone: Bool
    let width: CGFloat
    let command: String
    let pick: (String?) -> Void
    let silent: (String?) -> Void
    let tall: (CGFloat) -> Void
    let ends: (String) -> Void
    let close: () -> Void
    @Environment(\.theme) private var theme

    /// A line of the list: one that runs, or what kind the ones under it are.
    private enum Line: Identifiable {
        case kind(String, isFirst: Bool), task(SideTask)

        var id: String {
            switch self {
            case .kind(let title, _): "kind \(title)"
            case .task(let task): task.id
            }
        }
    }

    private var lines: [Line] {
        let parts = work.behindParts
        return parts.flatMap { part in (part.title.isEmpty ? [] : [.kind(part.title, isFirst: part == parts.first)]) + part.tasks.map(Line.task) }
    }

    /// How high the list of a piece of work is.
    static func height(of work: Work) -> CGFloat {
        let kinds = work.behindParts.filter { !$0.title.isEmpty }.count
        return CGFloat(work.background.count) * BehindRow.height + 8 + CGFloat(kinds) * kind + CGFloat(max(0, kinds - 1)) * 4
    }

    private static let kind: CGFloat = 27

    var body: some View {
        // The one that is left of several goes back to them. A single one has nothing behind it.
        let back: (() -> Void)? = work.background.count > (isGone ? 0 : 1) ? { pick(nil) } : nil
        VStack(spacing: 0) {
            ZStack {
                if let shown, shown.isHelper {
                    HelperView(task: shown, work: work, isGone: isGone, width: width, back: back, tall: tall, ends: { ends(shown.id) }, close: close)
                        .id(shown.id).transition(.swaps)
                } else if let shown {
                    BehindOutput(task: shown, work: work, back: back, silent: { silent($0 ? shown.id : nil) }, close: close).id(shown.id).transition(.swaps)
                } else {
                    list.transition(.swaps)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            if !command.isEmpty, shown?.isHelper != true { resume.transition(.swaps) }
        }
        .accessibilityElement(children: .contain)
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Background").font(.ui(13.5, .semibold)).foregroundStyle(theme.text)
                Spacer(minLength: 8)
                Text("⌘J").font(.round(11, .medium)).foregroundStyle(theme.text3)
                CloseSign(close: close)
            }
            .padding(.leading, 18).padding(.trailing, 10)
            .frame(height: Self.head)
            if work.background.isEmpty {
                Text("Nothing runs in the background.").font(.ui(12.5)).foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 6)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(lines) { line in
                            switch line {
                            case .kind(let title, let isFirst):
                                Text(title).font(.ui(11.5, .semibold)).foregroundStyle(theme.text3).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10).padding(.top, 7)
                                    .frame(height: Self.kind, alignment: .top)
                                    .padding(.top, isFirst ? 0 : 4)
                                    .transition(.folds)
                            case .task(let task):
                                BehindRow(task: task, work: work.id, agent: work.agent, folder: work.folder) { pick(task.id) }.transition(.folds)
                            }
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                    .animation(Motion.fold, value: lines.map(\.id))
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    /// The same session in a terminal. Its command is long, and nobody reads it: it is there to copy.
    private var resume: some View {
        HStack(spacing: 10) {
            Text("Continue in Terminal").font(.ui(12.5)).foregroundStyle(theme.text2).lineLimit(1)
            Spacer(minLength: 0)
            CopySign(words: command).help(command)
        }
        .padding(.horizontal, 18)
        .frame(height: Self.foot)
        .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.horizontal, 18) }
        .contentShape(Rectangle())
        .help(command)
    }
}

private struct CopySign: View {
    let words: String
    @Environment(\.theme) private var theme
    @State private var isCopied = false

    var body: some View {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(words, forType: .string)
                isCopied = true
            } label: {
                Text(isCopied ? "Copied" : "Copy").font(.ui(12, .semibold)).foregroundStyle(theme.text2).turns(isCopied)
                    .frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .fixedSize()
            .onChange(of: words) { isCopied = false }
    }
}

private struct CloseSign: View {
    let close: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.text2)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Close it. What runs goes on.")
        .accessibilityLabel("Close")
    }
}

/// Ends something that runs: a round button with a small square.
private struct StopSign: View {
    let task: SideTask
    let work: String
    /// Told that the user ends it.
    var ends: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isEnding = false

    var body: some View {
        Button {
            isEnding = true
            ends()
            model.perform(.stopTask(work: task.home ?? work, task: task.id))
            // One that can't be stopped by itself is still there after a while, and may be asked again.
            Task {
                try? await Task.sleep(for: .seconds(8))
                isEnding = false
            }
        } label: {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(theme.text).frame(width: 8, height: 8)
                .frame(width: 24, height: 24).background(Circle().fill(theme.ink.opacity(0.1))).contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .disabled(isEnding)
        .opacity(isEnding ? 0.4 : 1)
        .help("Stop it")
        .accessibilityLabel("Stop \(task.name)")
    }
}

extension SideTask {
    /// One in someone's terminal belongs to that.
    fileprivate var canStop: Bool { status == .inProgress && home == nil }

    fileprivate func time(_ clock: Clock) -> String {
        switch status {
        case .failed: "Stopped early"
        case .waiting: "Waits for you"
        case .queued: "Waits"
        case .scheduled: "Planned"
        case .inProgress: startedAt.map { Clock.span(clock.now.timeIntervalSince($0)) } ?? ""
        }
    }
}

private struct TaskSign: View {
    let status: SideTask.Status

    var body: some View {
        Group { if status == .inProgress { Equalizer() } else { StatusDot(light: status == .failed ? .flare : .ember, size: 7) } }.frame(width: 16)
    }
}

/// Reads again and again what something wrote or did, for as long as somebody can see it.
private struct ReadsOutput: ViewModifier {
    let task: SideTask
    let work: String
    /// Where the work is, which a helper's paths are told from.
    let folder: String
    /// It left the list: then it is over, and tells nothing new once it said so.
    var isGone = false
    @Binding var written: SideTask.Told?
    @Binding var isAsked: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.pagePlace) private var place

    func body(content: Content) -> some View {
        content.task(id: "\(task.status.rawValue) \(isGone)") {
            while !Task.isCancelled {
                if !isAsked || (!place.isBehind && !model.isResting) {
                    let now = await model.source?.written(by: task.id, of: task.home ?? work, in: folder)
                    if Task.isCancelled { return }
                    if now != nil || !isAsked, written != now { written = now }
                    isAsked = true
                    if now?.isOver == true || (isGone && now == nil) { return }
                }
                if task.status == .failed { return }
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }
}

/// One of several: its name, its last line, and since when it runs. Under the pointer that makes room for the button that stops it.
/// A helper has its agent's mark, and says what it is at.
private struct BehindRow: View {
    static let height: CGFloat = 52
    let task: SideTask
    let work: String
    let agent: String
    let folder: String
    let open: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var written: SideTask.Told?
    @State private var isAsked = false
    @State private var isOver = false

    private var last: String {
        let wrote = written?.output ?? ""
        if task.status == .failed { return SideTask.reason(in: wrote) ?? "" }
        return (task.isHelper ? written?.doing : SideTask.lastLine(of: wrote)) ?? ""
    }

    var body: some View {
        let showsStop = isOver && task.canStop
        ZStack(alignment: .trailing) {
            Button(action: open) {
                HStack(spacing: task.isHelper ? 7 : 11) {
                    // Its ring is wider than the bars are. The words of both begin at the same place.
                    if task.isHelper { HelperSign(agent: agent, ring: task.ring).padding(.leading, -4) } else { TaskSign(status: task.status) }
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(task.name).font(.ui(13, .medium)).foregroundStyle(theme.text)
                        if !last.isEmpty { Text(last).font(.ui(11.5)).foregroundStyle(theme.text3) }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(task.time(model.clock)).font(.ui(11.5)).monospacedDigit().foregroundStyle(theme.text3).lineLimit(1).fixedSize().opacity(showsStop ? 0 : 1)
                }
                .padding(.horizontal, 10)
                .frame(height: Self.height)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOver ? theme.hovered : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.99))
            .help(task.whole)
            if showsStop { StopSign(task: task, work: work).padding(.trailing, 10).transition(.scale(scale: 0.8).combined(with: .opacity)) }
        }
        .hovers($isOver)
        .modifier(ReadsOutput(task: task, work: work, folder: folder, written: $written, isAsked: $isAsked))
    }
}

/// The end of what one of them wrote. If it stopped with an error, why comes first, and what can be done about it last.
private struct BehindOutput: View {
    let task: SideTask
    let work: Work
    let back: (() -> Void)?
    let silent: (Bool) -> Void
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var told: SideTask.Told?
    @State private var isAsked = false
    @State private var lines: [LogLine] = []
    @State private var showsWhole = false

    private var isBroken: Bool { task.status == .failed }
    private var written: String? { told?.output }
    private var reason: String? { SideTask.reason(in: written ?? "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                if let back { BackSign(back: back) }
                TaskSign(status: task.status)
                title
                Text(task.time(model.clock)).font(.ui(11.5)).monospacedDigit().foregroundStyle(theme.text3).lineLimit(1).fixedSize()
                if task.canStop { StopSign(task: task, work: work.id) }
                CloseSign(close: close)
            }
            .padding(.leading, back == nil ? 18 : 10).padding(.trailing, 10)
            .frame(height: BehindPanel.head)
            if showsWhole {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ScrollView { CodeLineText(text: task.whole).font(.code(11.5)).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 96).fixedSize(horizontal: false, vertical: true)
                    CopySign(words: task.whole)
                }
                .padding(.horizontal, 18).padding(.bottom, 8).transition(.unfolds)
            }
            if isBroken, isAsked {
                Text(reason ?? "Stopped with an error").font(.ui(12.5)).foregroundStyle(theme.text2).lineLimit(3).textSelection(.enabled)
                    .padding(.horizontal, 18).padding(.bottom, 6)
            }
            if isBroken, isAsked, written?.isEmpty ?? true { Spacer(minLength: 0) } else { page }
            if isBroken { FixButtons(task: task, work: work, reason: reason, close: close) }
        }
        .onChange(of: written) { lines = (written ?? "").trimmingCharacters(in: .newlines).split(separator: "\n", omittingEmptySubsequences: false).suffix(300).map { LogLine($0) } }
        .onChange(of: isAsked && !showsWhole && (written ?? "").isEmpty) { silent($1) }
        .modifier(ReadsOutput(task: task, work: work.id, folder: work.folder, written: $told, isAsked: $isAsked))
    }

    /// What it is called. Where its command is more than that, a click shows all of it.
    private var title: some View {
        let words = Text(task.name).font(.ui(13.5, .semibold)).foregroundStyle(theme.text)
        return Button { withAnimation(Motion.fold) { showsWhole.toggle() } } label: {
            HStack(spacing: 6) {
                FadesOut { words }
                if task.whole != task.name || showsWhole || task.name.count > 34 {
                    Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(theme.text3).rotationEffect(.degrees(showsWhole ? -180 : 0))
                }
                Spacer(minLength: 6)
            }
            .frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.99))
        .help(task.whole)
        .accessibilityHint("Shows the whole command")
    }

    /// Each line stays one. What is longer fades out at the edge, and two fingers bring it in.
    private var page: some View {
        ScrollView([.horizontal, .vertical]) {
            Group {
                if written?.isEmpty == false {
                    Text(marked).font(.code(11.5)).lineSpacing(4).textSelection(.enabled).tint(theme.text(.glacier)).fixedSize()
                } else {
                    Text(!isAsked ? "" : written == nil ? "It tells its agent what came of it once it’s done." : "It wrote nothing yet.").font(.ui(12)).foregroundStyle(theme.text3)
                }
            }
            .foregroundStyle(theme.text2)
            .padding(.init(top: 12, leading: 18, bottom: 12, trailing: 24))
        }
        .defaultScrollAnchor(.bottomLeading)
        .defaultScrollAnchor(.topLeading, for: .alignment)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14); Color.black } }
        .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24) } }
    }

    /// What it wrote, with its few colors.
    private var marked: AttributedString {
        var all = AttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { all += AttributedString("\n") }
            for part in line.parts {
                var piece = AttributedString(part.text)
                switch part.kind {
                case .plain: break
                case .faint: piece.foregroundColor = theme.text3.opacity(0.7)
                case .path: piece.foregroundColor = theme.text(.glacier)
                case .bad: piece.foregroundColor = theme.text(.flare)
                case .link(let address): piece.link = URL(string: address)
                }
                all += piece
            }
        }
        return all
    }

}

/// A line that stays one: what doesn't fit of it fades out at the edge.
private struct FadesOut<Words: View>: View {
    @ViewBuilder let words: Words

    var body: some View {
        ViewThatFits(in: .horizontal) {
            words.fixedSize()
            words.fixedSize().frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).clipped()
                .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28) } }
        }
    }
}

private struct BackSign: View {
    let back: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: back) {
            Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text2).frame(width: 24, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Back to all of them")
        .accessibilityLabel("Back")
    }
}

/// What can be done about one that stopped with an error: its agent can be asked, or it is taken away.
private struct FixButtons: View {
    let task: SideTask
    let work: Work
    let reason: String?
    let close: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            // In a session of a terminal nothing can be said from here.
            if work.elsewhere == nil {
                Button("Ask \(model.agentName(for: work)) to fix it", action: ask).buttonStyle(.star(.go, size: .small)).fixedSize()
                    .help("Writes it into the box. You send it.")
            }
            Button("Dismiss") {
                model.perform(.stopTask(work: task.home ?? work.id, task: task.id))
            }
            .buttonStyle(.star(size: .small)).fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.init(top: 4, leading: 18, bottom: 14, trailing: 18))
    }

    private func ask() {
        let words = ["“\(task.whole)” stopped in the background with an error.", reason.map { "It said: \($0)" }, "Please find out why, and fix it."].compactMap { $0 }.joined(separator: " ")
        let before = model.drafts[work.id] ?? ""
        model.drafts[work.id] = before.isEmpty ? words : "\(before)\n\n\(words)"
        close()
        model.focus = work.id
    }
}

/// The thread that a helper's steps hang on. It begins at the first of them and ends at the last. The one that goes on is green.
private struct HelperRail: View {
    let isFirst: Bool
    let isLast: Bool
    let isNow: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let thread = theme.ink.opacity(0.12)
        ZStack {
            VStack(spacing: 0) {
                (isFirst ? Color.clear : thread).frame(width: 1)
                (isLast ? Color.clear : thread).frame(width: 1)
            }
            Circle().fill(isNow ? Light.green.color : theme.ink.opacity(0.32))
                .frame(width: isNow ? 6 : 4, height: isNow ? 6 : 4)
                .shadow(color: isNow ? Light.green.color.opacity(0.9) : .clear, radius: 4)
        }
        .frame(width: Rail.width)
        .frame(maxHeight: .infinity)
        .animation(Motion.quick, value: isNow)
        .accessibilityHidden(true)
    }
}

/// A helper that is looked at: what it was asked, what it does step by step, and what it says. Once it is done, its report.
private struct HelperView: View {
    static let width: CGFloat = 480
    let task: SideTask
    let work: Work
    /// It left the list while somebody looked at it: then it is done.
    let isGone: Bool
    let width: CGFloat
    let back: (() -> Void)?
    let tall: (CGFloat) -> Void
    /// Told that the user ends it: then it goes like any other, and isn't shown as done.
    let ends: () -> Void
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var told: SideTask.Told?
    @State private var isAsked = false
    @State private var showsAsked = false
    @State private var showsSteps = false
    /// When it was seen to be done, which says how long it took.
    @State private var endedAt: Date?
    @State private var isOverFold = false

    private var isDone: Bool { isGone || told?.isOver == true }
    private var isBroken: Bool { task.status == .failed && !isDone }
    /// One that is over is at nothing any more, whatever its last step said.
    private var steps: [Step] {
        (told?.steps ?? []).map { step in
            var step = step
            if isDone || isBroken { step.isNow = false }
            return step
        }
    }
    private var words: String { (told?.output ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var asked: String { (told?.asked ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The steps in a line, as a talk says it: “3 steps so far”, “Worked in 5 steps · 1 didn’t work”.
    private var count: String {
        var fold = Fold(id: task.id, range: 0..<steps.count)
        (fold.steps, fold.isLive) = (steps.count, !isDone)
        fold.failed = steps.filter { !$0.problem.isEmpty && !$0.wasRefused }.count
        return fold.words
    }

    private var time: String {
        guard isDone else { return task.time(model.clock) }
        guard let endedAt, let since = task.startedAt else { return "Done" }
        return Clock.span(endedAt.timeIntervalSince(since))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !asked.isEmpty { question }
                    if isDone { report } else { way }
                }
                // As wide as it will be, from the first moment on: the island grows around words that stand still.
                .frame(width: width, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall($0) }
            }
            .defaultScrollAnchor(isDone ? .top : .bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(isDone)
            .transition(.swaps)
            if isBroken { FixButtons(task: task, work: work, reason: SideTask.reason(in: words), close: close) } else { foot }
        }
        .animation(Motion.fold, value: isDone)
        .onChange(of: isDone, initial: true) { if isDone, endedAt == nil { endedAt = model.clock.now } }
        .modifier(ReadsOutput(task: task, work: work.id, folder: work.folder, isGone: isGone, written: $told, isAsked: $isAsked))
    }

    private var head: some View {
        HStack(spacing: 7) {
            if let back { BackSign(back: back) }
            HelperSign(agent: work.agent, name: model.agentName(for: work), ring: isDone ? .done : task.ring)
            FadesOut { Text(task.name).font(.ui(13.5, .semibold)).foregroundStyle(theme.text) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(task.title)
            Text(time).font(.ui(11.5)).monospacedDigit().foregroundStyle(theme.text3).lineLimit(1).fixedSize().padding(.trailing, 2)
            if task.canStop, !isDone { StopSign(task: task, work: work.id, ends: ends) }
            CloseSign(close: close)
        }
        .padding(.leading, back == nil ? 14 : 8).padding(.trailing, 10)
        .frame(height: BehindPanel.head)
    }

    /// What it was asked, in one quiet line. A click shows all of it.
    private var question: some View {
        Button { withAnimation(Motion.fold) { showsAsked.toggle() } } label: {
            Text(asked).font(.ui(12.5)).lineSpacing(2.5).foregroundStyle(theme.text3).lineLimit(showsAsked ? nil : 1)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.bottom, 9)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.995))
        .help(showsAsked ? "What it was asked" : "What it was asked. A click shows all of it.")
        .accessibilityLabel("It was asked: \(asked)")
    }

    /// What it does on its way, the newest last, and under that what it said last if it isn't at a step.
    @ViewBuilder private var way: some View {
        if steps.isEmpty, words.isEmpty {
            Text(isAsked ? "It tells its agent what came of it once it’s done." : "").font(.ui(12)).foregroundStyle(theme.text3)
                .padding(.horizontal, 18).padding(.bottom, 12)
        } else {
            let says = !words.isEmpty && steps.last?.isNow != true
            VStack(alignment: .leading, spacing: 0) {
                trail(endsWithWords: says)
                if says {
                    MarkText(text: words, size: 12.5).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, Rail.room)
                        .background(alignment: .topLeading) { HelperRail(isFirst: steps.isEmpty, isLast: true, isNow: false).frame(height: 26) }
                        .transition(.opacity)
                }
            }
            .padding(.leading, 10).padding(.trailing, 18).padding(.bottom, 10)
            .animation(Motion.arrive, value: steps.count)
            .animation(Motion.arrive, value: words)
        }
    }

    private func trail(endsWithWords: Bool = false) -> some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            ActLine(step: step, hasRail: false)
                .padding(.leading, Rail.room)
                .background(alignment: .leading) { HelperRail(isFirst: index == 0, isLast: index == steps.count - 1 && !endsWithWords, isNow: step.isNow) }
                .transition(.asymmetric(insertion: .offset(y: 7).combined(with: .opacity), removal: .opacity))
        }
    }

    /// What came of it. How it got there is one line that opens.
    @ViewBuilder private var report: some View {
        if !steps.isEmpty {
            Button { withAnimation(Motion.fold) { showsSteps.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .heavy)).rotationEffect(.degrees(showsSteps ? 90 : 0)).frame(width: 10)
                    Text(count).font(.ui(12, .medium)).lineLimit(1)
                }
                .foregroundStyle(isOverFold ? theme.text : theme.text2)
                .padding(.leading, 9).padding(.trailing, 12)
                .frame(height: 26)
                .background(Capsule().fill(theme.ink.opacity(isOverFold ? 0.11 : 0.06)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle(scale: 0.97))
            .hovers($isOverFold)
            .padding(.leading, 18).padding(.bottom, 9)
            .help(showsSteps ? "Fold what it did on the way" : "See what it did on the way")
            .accessibilityValue(showsSteps ? "open" : "folded")
            if showsSteps {
                VStack(alignment: .leading, spacing: 0) { trail() }.padding(.leading, 10).padding(.trailing, 18).padding(.bottom, 8).transition(.unfolds)
            }
        }
        if words.isEmpty {
            Text("It told its agent what came of it.").font(.ui(12)).foregroundStyle(theme.text3).padding(.horizontal, 18).padding(.bottom, 12)
        } else {
            MarkText(text: words, size: 13).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.bottom, 14)
        }
    }

    /// What somebody takes along: its report, or on the way what it did and said so far.
    private var copied: String {
        if isDone { return words }
        return (steps.map { [$0.words(), $0.about, $0.more].filter { !$0.isEmpty }.joined(separator: " ") } + [words]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private var foot: some View {
        let says = isDone ? (words.isEmpty ? "It’s done" : "Its agent has this report") : steps.isEmpty ? "Works in the background" : count
        return HStack(spacing: 10) {
            Text(says).font(.ui(12.5)).monospacedDigit().foregroundStyle(theme.text2).lineLimit(1).turns(says)
            Spacer(minLength: 0)
            if !copied.isEmpty { CopySign(words: copied).transition(.opacity) }
        }
        .padding(.horizontal, 18)
        .frame(height: BehindPanel.foot)
        .overlay(alignment: .top) { theme.edge.frame(height: 1).padding(.horizontal, 18) }
        .animation(Motion.quick, value: copied.isEmpty)
    }
}

/// Closes an island or a card on a click anywhere else, which still does what it is for, and on Esc.
struct ClosesOutside: NSViewRepresentable {
    let isCovered: Bool
    let close: () -> Void

    func makeNSView(context: Context) -> Watch { Watch() }

    func updateNSView(_ view: Watch, context: Context) { (view.isCovered, view.close) = (isCovered, close) }

    static func dismantleNSView(_ view: Watch, coordinator: ()) { view.stop() }

    final class Watch: NSView {
        var isCovered = false
        var close: () -> Void = {}
        private var presses: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func stop() {
            if let presses { NSEvent.removeMonitor(presses) }
            presses = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            presses = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
                guard let self, !isCovered, event.window === window, !isHiddenOrHasHiddenAncestor else { return event }
                if event.type == .keyDown {
                    guard event.keyCode == 53, !FieldDrops.isComposing else { return event }
                    close()
                    return nil
                }
                if !bounds.contains(convert(event.locationInWindow, from: nil)) { close() }
                return event
            }
        }
    }
}
