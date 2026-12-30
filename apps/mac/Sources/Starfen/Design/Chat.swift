import StarfenKit
import SwiftUI

/// How wide what is read is: one column in the middle of the page, with the sky around it.
enum Page {
    static let column: CGFloat = 640
    static let wide: CGFloat = 760
    /// The room at the left of what an agent says, for its face.
    static let face: CGFloat = 36
}

extension View {
    /// Puts what is read in the middle of the page, no wider than is good to read.
    func column(_ width: CGFloat = Page.column, alignment: Alignment = .leading) -> some View {
        frame(maxWidth: width, alignment: alignment).frame(maxWidth: .infinity)
    }
}

// MARK: What was said

/// The shape of what one side said. The last of a row has a small corner at the side of whoever said it.
struct BubbleShape: InsettableShape {
    var isMine = false
    var isLast = true
    var radius: CGFloat = 19
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let room = rect.insetBy(dx: inset, dy: inset)
        let round = max(0, min(radius, room.height / 2) - inset)
        let small = isLast ? min(round, 6) : round
        return UnevenRoundedRectangle(
            topLeadingRadius: round, bottomLeadingRadius: isMine ? round : small,
            bottomTrailingRadius: isMine ? small : round, topTrailingRadius: round, style: .continuous
        ).path(in: room)
    }

    func inset(by amount: CGFloat) -> BubbleShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// What one side said, as a thin sheet of glass. The user's own has the one color in the talk.
struct ChatBubble<Content: View>: View {
    var isMine = false
    var place = Talk.Place()
    /// The light that goes around it while it is being written.
    var live: Phase?
    /// More room around what is long and has parts, such as titles and tables.
    var isRoomy = false
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme
    @GlassHere private var glass

    var body: some View {
        let shape = BubbleShape(isMine: isMine, isLast: place.isLast)
        content
            .padding(.horizontal, isRoomy ? 17 : 14)
            .padding(.vertical, isRoomy ? 13 : 8.5)
            .foregroundStyle(isMine ? Color.white : theme.text)
            .glass(.sheet, in: shape, fill: isMine ? glass.mine : nil)
            .overlay {
                if let live { LiveRim(shape: shape, phase: live).transition(.opacity) }
            }
    }
}

/// One line of a talk: what was said, at the side of whoever said it. An agent's last line of a row carries
/// its face, and the time shows when the pointer is over the line.
struct ChatRow<Face: View, Content: View>: View {
    var isMine = false
    var place = Talk.Place()
    var time: String?
    /// Whether it is a card, which is as wide as before once it has a time.
    var isCard = false
    /// How far the time stands above the lower edge.
    var low: CGFloat = 9
    @ViewBuilder var face: Face
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme
    @Environment(\.isSnug) private var isSnug
    @State private var isOver = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isMine {
                Spacer(minLength: isSnug ? 40 : 72)
                stamp
                content
            } else {
                Group {
                    if place.isLast { face } else { Color.clear }
                }
                .frame(width: 28, height: 28)
                .leavesTheCard()
                content
                if isCard {
                    Spacer(minLength: isSnug ? 0 : 44).overlay(alignment: .bottomLeading) { if !isSnug { stamp } }
                } else {
                    stamp
                    Spacer(minLength: isSnug ? 8 : 44)
                }
            }
        }
        .padding(.top, place.isFirst ? 12 : isCard ? 8 : 3)
        .contentShape(Rectangle())
        .onHover { isOver = $0 }
    }

    @ViewBuilder private var stamp: some View {
        if let time {
            Text(time).font(.ui(11)).foregroundStyle(theme.text3).fixedSize()
                .opacity(isOver ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isOver)
                .padding(.bottom, low)
                .accessibilityHidden(!isOver)
        }
    }
}

/// The time, in the middle of the talk: where a day begins, and after nobody said anything for a while.
struct TimeMark: View {
    let date: Date
    var namesDay = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            if namesDay { Text(Talk.day(date, clock: model.clock)).fontWeight(.semibold).foregroundStyle(theme.text2) }
            Text(model.clock.time(date))
        }
        .font(.ui(11.5))
        .foregroundStyle(theme.text3)
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A few quiet words in a talk: who it came from, or what became of it.
struct ChatNote: View {
    let text: String
    var isMine = false
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text).font(.ui(11)).foregroundStyle(theme.text3).lineLimit(1)
            .padding(.leading, isMine ? 0 : Page.face + 12)
            .padding(.trailing, isMine ? 6 : 0)
            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
    }
}

// MARK: What it did

/// What an agent is at, as its light tells it: each has its two colors, and its pace.
enum Phase: Equatable, Sendable {
    case thinking, reading, searching, writing, running, talking

    var lights: (Light, Light) {
        switch self {
        case .thinking: (.violet, .pink)
        case .reading: (.glacier, .violet)
        case .searching: (.glacier, .pink)
        case .writing: (.green, .glacier)
        case .running: (.green, .violet)
        case .talking: (.violet, .glacier)
        }
    }

    /// How fast its light moves: thinking is slow, running something is quick.
    var pace: Double {
        switch self {
        case .thinking: 0.7
        case .reading, .searching: 1
        case .talking: 1.1
        case .writing: 1.25
        case .running: 1.6
        }
    }

    /// What a step is, among these.
    init(_ step: Step) {
        switch step.type {
        case "read", "list": self = .reading
        case "search", "fetch", "web_search": self = .searching
        case "edit", "create", "delete", "skill_new", "skill_change": self = .writing
        case "execute", "computer": self = .running
        default: self = .thinking
        }
    }
}

extension Step {
    /// The sign of what kind of step it is.
    var symbol: String {
        switch type {
        case "execute": return "apple.terminal"
        case "list": return "folder"
        case "search": return "magnifyingglass"
        case "fetch", "web_search": return "globe"
        case "delete": return "trash"
        case "todo": return "checklist"
        case "plan": return "list.bullet.rectangle"
        case "ask", "access": return "questionmark.bubble"
        case "delegate": return "arrow.triangle.branch"
        case "connection": return "puzzlepiece.extension"
        case "skill": return "book.closed"
        case "skill_new", "skill_change", "skill_away": return "graduationcap"
        case "computer": return "desktopcomputer"
        case "schedule", "wake": return "clock"
        case "other": return "gearshape"
        case "edit": return "pencil"
        default:
            switch FileEntry.kind(of: about) {
            case .sheet: return "tablecells"
            case .image: return "photo"
            case .folder: return "folder"
            default: return "doc"
            }
        }
    }

    /// Whether it is about words, and not about a file or a command.
    var isPlain: Bool {
        ["todo", "plan", "ask", "access", "delegate", "connection", "skill", "skill_new", "skill_change", "skill_away", "web_search", "search", "schedule", "wake", "computer", "other"].contains(type)
    }
}

/// The thread that what an agent did hangs on, at the left of its lines: one after the other, down to what
/// it says in the end. It stands behind a line, as high as the line is.
struct Rail: View {
    enum Mark { case dot, thought, none }

    var mark: Mark = .dot
    /// The light of what goes on, if this is part of it.
    var live: Phase?
    /// Whether it is the one that goes on right now.
    var isNow = false
    @Environment(\.theme) private var theme

    var body: some View {
        let light = live?.lights.0.color
        ZStack {
            Capsule().fill(light?.opacity(0.3) ?? theme.ink.opacity(0.12)).frame(width: 1)
            switch mark {
            case .dot:
                Circle().fill(isNow ? (light ?? theme.ink) : theme.ink.opacity(0.32))
                    .frame(width: isNow ? 6 : 4, height: isNow ? 6 : 4)
                    .shadow(color: isNow ? (light ?? .clear).opacity(0.9) : .clear, radius: 4)
            case .thought:
                ThoughtMark(size: 11).foregroundStyle(theme.text(.violet))
            case .none:
                EmptyView()
            }
        }
        .frame(width: Rail.width)
        .frame(maxHeight: .infinity)
        .animation(Motion.glide, value: live)
        .animation(Motion.quick, value: isNow)
        .accessibilityHidden(true)
    }

    /// As wide as a face in the talk, so that the thread runs down to the face of whoever is at it.
    static let width: CGFloat = 28
    /// Where a line begins that hangs on it.
    static let room: CGFloat = 36
}

extension View {
    /// Hangs a line of what an agent did on the thread at its left.
    func railed(_ mark: Rail.Mark = .dot, live: Phase?, isNow: Bool = false) -> some View {
        padding(.leading, Rail.room).background(alignment: .leading) { Rail(mark: mark, live: live, isNow: isNow) }
    }
}

/// What an agent thought and did on the way to its last words, as one line that opens.
struct FoldLine: View, Equatable {
    let fold: Fold
    let isOpen: Bool
    /// How many there are in the talk. With one more, the ways to open them all lead to that one too.
    var among = 1
    /// Opens it or folds it. True when all of them are meant.
    var flip: (Bool) -> Void
    var setAll: (Bool) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.listHand) private var hand
    @State private var isHovered = false

    static func == (one: FoldLine, other: FoldLine) -> Bool {
        one.fold == other.fold && one.isOpen == other.isOpen && one.among == other.among
    }

    var body: some View {
        Button {
            hand?.hold()
            flip(NSEvent.modifierFlags.contains(.option))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .heavy))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 10)
                Text(fold.words).font(.ui(12, .medium)).lineLimit(1).turns(fold.words)
            }
            .foregroundStyle(isHovered ? theme.text : theme.text2)
            .padding(.leading, 9)
            .padding(.trailing, 12)
            .frame(height: 26)
            .background(Capsule().fill(theme.ink.opacity(isHovered ? 0.11 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.97))
        // Its sign stands in the column of the thread that the steps hang on.
        .padding(.leading, Rail.width / 2 - 14)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hovers($isHovered)
        .help(isOpen ? "Fold what it did on the way. With ⌥, in every turn." : "See what it did on the way. With ⌥, in every turn.")
        .accessibilityLabel(fold.words)
        .accessibilityValue(isOpen ? "open" : "folded")
        .contextMenu {
            Button("Open Every Turn") {
                hand?.hold()
                setAll(true)
            }
            Button("Fold Every Turn") {
                hand?.hold()
                setAll(false)
            }
        }
        .animation(Motion.quick, value: isOpen)
    }
}

/// Something the agent did, as one quiet line between what was said.
struct ActLine: View {
    let step: Step
    /// The light of what goes on, if this step is part of it.
    var live: Phase?
    /// Whether it waits for a yes right now.
    var isWanted = false
    /// Whether what the user said to it stands right under it, and needs no words here.
    var isDecided = false
    /// Whether it hangs on the thread, as in a talk. In a narrow list it stands alone.
    var hasRail = true
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var isOver = false

    var body: some View {
        if hasRail {
            line.railed(live: live, isNow: step.isNow)
        } else {
            line
        }
    }

    private var line: some View {
        HStack(spacing: 6) {
            // What it read or wrote is a click away, once it is there.
            if step.files.isEmpty || step.isNow || step.isUnfinished || !step.problem.isEmpty {
                deed
            } else {
                LookButton(help: "Look at \(step.about)") { model.look(atFile: step.files[0], among: step.files, place: $0) } label: { deed }
                    .onHover { isOver = $0 }
                    .accessibilityHint("Opens a look at it")
            }
            end
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.text3)
        .frame(height: 24)
    }

    private var deed: some View {
        HStack(spacing: 6) {
            Image(systemName: step.symbol).font(.system(size: 11, weight: .medium)).frame(width: 14)
            Text(step.words(isWanted: isWanted)).font(.ui(12, .semibold)).foregroundStyle(theme.text2).fixedSize()
            if step.type == "execute" || !step.isPlain {
                Text(step.about).font(.code(11.5)).lineLimit(1).truncationMode(.middle).foregroundStyle(isOver ? theme.text(.glacier) : theme.text3)
            } else {
                Text(step.about).font(.ui(12)).lineLimit(1).foregroundStyle(isOver ? theme.text(.glacier) : theme.text3)
            }
            if !step.more.isEmpty { Text(step.more).font(.ui(12)).lineLimit(1).layoutPriority(-1) }
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.12), value: isOver)
    }

    @ViewBuilder private var end: some View {
        if step.isNow {
            EmptyView()
        } else if !step.problem.isEmpty {
            if step.wasRefused {
                if !isDecided {
                    Label(step.problem == Step.undecided ? "not decided" : "you said no", systemImage: "hand.raised.fill").labelStyle(.titleAndIcon)
                        .font(.ui(11, .medium)).fixedSize()
                }
            } else {
                Label("didn’t work", systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon)
                    .font(.ui(11, .medium)).foregroundStyle(theme.text(.ember)).fixedSize()
                    .help(step.problem)
            }
        } else if !step.answer.isEmpty {
            Label(step.answer.clipped(22), systemImage: "checkmark").labelStyle(.titleAndIcon)
                .font(.ui(11, .medium)).foregroundStyle(theme.text(.green)).fixedSize()
                .help(step.answer)
        } else {
            if let added = step.added { Text("+\(added)").font(.code(11, .semibold)).foregroundStyle(theme.text(.green)) }
            if let removed = step.removed { Text("−\(removed)").font(.code(11, .semibold)).foregroundStyle(theme.text(.flare)) }
        }
    }
}

/// What the agent thought before it acted: a line on the same thread, in the color of thinking.
struct ThoughtLine: View {
    let text: String
    var live: Phase?

    var body: some View {
        MarkText(text: text, size: 12.5, voice: .thought)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .railed(.thought, live: live)
    }
}

// MARK: While it works

/// What an agent is at, as the bubble at the end of its talk tells it.
struct Doing: Equatable {
    var phase: Phase
    /// In a few words: "Editing site/map.html".
    var words: String
    var symbol: String?
    /// Whether it is at a computer of its own, whose screen can be looked at meanwhile.
    var isAtComputer = false
}

/// Tells what an agent does at a pace that can be read. A step that ends gives way to thinking only after a moment, since the
/// next is often right behind it. One that begins is told after a blink: when a yes is needed first, its card is there by then.
struct Paced<Content: View>: View {
    let doing: Doing?
    @ViewBuilder var content: (Doing?) -> Content
    @State private var shown: Doing?
    @State private var follows = false
    @State private var changedAt = Date.distantPast

    var body: some View {
        content(follows ? shown ?? doing : doing)
            .task(id: doing) {
                guard follows else {
                    (shown, follows) = (doing, true)
                    return
                }
                var wait = 0.0
                // What it says, and that it began or ended, is told at once.
                if let now = shown, let next = doing, now.phase != .talking, next.phase != .talking {
                    let fallsBack = next.phase == .thinking && now.phase != .thinking
                    wait = fallsBack ? 0.45 : max(0.1, 0.24 - Date().timeIntervalSince(changedAt))
                }
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, shown != doing else { return }
                changedAt = Date()
                withAnimation(Motion.arrive) { shown = doing }
            }
    }
}

extension AnyTransition {
    /// For the rows of a talk. What comes in is brought into sight by the one who looks after the list, and what
    /// leaves is gone before the rest closes over it.
    static var leaves: AnyTransition {
        .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12)))
    }
}

/// A ring of light around a face: whoever it is, is at it.
struct Halo: ViewModifier {
    var phase: Phase?

    func body(content: Content) -> some View {
        content.overlay {
            if let phase {
                LiveRim(shape: Circle(), phase: phase, width: 1.5).padding(-3.5).transition(.opacity)
            }
        }
    }
}

extension View {
    /// Puts a ring of moving light around a face while its owner is at something.
    func halo(_ phase: Phase?) -> some View { modifier(Halo(phase: phase)) }
}

/// An agent that is at it, where what it says will be: a piece of glass with a small aurora in it. The
/// colors and the pace of the light tell what it does, and the words pass a glint along.
struct WorkingBubble: View {
    var phase: Phase
    /// What it does, in a few words: "Editing site/map.html".
    var words: String
    var symbol: String?
    /// How far it is with what it set out to do, if it keeps a list.
    var progress: Double?
    var place = Talk.Place()
    /// Whether a click on it leads somewhere: then it says so at its end.
    var leads = false
    @Environment(\.theme) private var theme

    var body: some View {
        let shape = BubbleShape(isLast: place.isLast)
        let light = phase.lights.0
        HStack(spacing: 8) {
            ZStack {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).id(symbol)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                } else {
                    LiveThought(size: 15, light: light)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .foregroundStyle(theme.text(light))
            .frame(width: 15, height: 15)
            // New words come up from below as the old ones leave, and the glass takes their width.
            Shimmer(text: words)
                .id(words)
                .transition(.blurReplace(.downUp))
            if leads {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.text3)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .frame(minWidth: 132, minHeight: 37, alignment: .leading)
        .clipShape(shape)
        .background {
            LivingLight(shape: shape, phase: phase).opacity(theme.sky == .night ? 0.9 : 1)
        }
        .overlay(alignment: .bottomLeading) {
            if let progress {
                GeometryReader { geometry in
                    Capsule().fill(light.color)
                        .frame(width: max(6, (geometry.size.width - 28) * min(1, max(0, progress))), height: 2)
                        .shadow(color: light.color.opacity(0.8), radius: 3)
                        .padding(.leading, 14)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 4)
                }
            }
        }
        .glass(.sheet, in: shape)
        .overlay { LiveRim(shape: shape, phase: phase) }
        .shadow(color: light.color.opacity(0.28 * theme.glow), radius: 14, y: 2)
        .talkBubble()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
    }
}

/// How long it has been at it, and how to stop it: a line under what goes on.
struct WorkingCaption: View {
    /// Since when it has been at it.
    var since: Date?
    var canStop = true
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture

    var body: some View {
        Group {
            if isPicture || since == nil {
                line(since == nil ? nil : 42)
            } else if let since {
                TimelineView(.periodic(from: since, by: 1)) { timeline in
                    line(timeline.date.timeIntervalSince(since))
                }
            }
        }
        .font(.ui(11))
        .monospacedDigit()
        .foregroundStyle(theme.text3)
        .padding(.leading, Page.face + 12)
        .padding(.top, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ seconds: TimeInterval?) -> some View {
        let parts = ["Working", seconds.map(Talk.stopwatch), canStop ? "esc to stop" : nil].compactMap { $0 }
        return Text(parts.joined(separator: " · "))
    }
}

// MARK: Writing

/// Where a talk fades in under the head of its page.
enum TalkFade {
    /// How far down from its top edge the talk fades in. A talk leaves this much room above its first line.
    static let room: CGFloat = 14
}

extension View {
    /// What scrolls away at the top fades out there, so nothing is cut in half under the head of the page.
    func fadesAtTop() -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: TalkFade.room)
                Color.black
            }
        }
    }
}

/// A talk with the box to write in floating over its end: what was said scrolls under the glass of the box,
/// and its last line comes to rest above it.
struct TalkPage<Talk: View, Box: View>: View {
    /// The name of the box, for files that are dropped anywhere on the talk.
    var takes: String?
    /// The talk, which is told how much room the box takes at its end.
    @ViewBuilder var talk: (CGFloat) -> Talk
    @ViewBuilder var box: Box
    @State private var room: CGFloat = 68
    @Environment(\.isSnug) private var isSnug

    var body: some View {
        ZStack(alignment: .bottom) {
            // A reader takes the room it is given. Without it, all around would be measured again when the talk grows.
            GeometryReader { _ in talk(room) }
                .fadesAtTop()
            box
                .padding(.horizontal, isSnug ? 12 : 24)
                .padding(.bottom, isSnug ? 12 : 16)
                .padding(.top, 6)
                .column()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
                .underLights(.stays)
        }
        .modifier(TakesFiles(box: takes))
    }
}

/// The button to send what was written.
struct SendButton: View {
    var action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up").font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Brand.violet))
                .shadow(color: Brand.violet.opacity(0.4 * theme.glow), radius: 6, y: 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(Motion.quick, value: isEnabled)
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .accessibilityLabel("Send")
        .help("Send (↩)")
    }
}

/// Goes left and right once for each time that it has to say no.
struct ShakesHead: GeometryEffect {
    var times: CGFloat
    var isStill = false
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: isStill ? 0 : 3.5 * sin(times * .pi * 4), y: 0))
    }
}

/// The button to stop an agent, where the one to send would be.
struct StopButton: View {
    var action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(theme.text).frame(width: 9, height: 9)
                .frame(width: 28, height: 28)
                .background(Circle().fill(theme.ink.opacity(0.16)))
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .accessibilityLabel("Stop")
        .help("Stop it (esc)")
    }
}

/// What a line of the list above the box does when it is chosen.
struct Offer: Identifiable {
    enum Kind { case files, command(Command) }

    var kind: Kind
    var id: String {
        switch kind {
        case .files: "+files"
        case .command(let command): command.name
        }
    }
}

/// Tells a box when something lies over it, and when it is to take the keys. The box itself isn't made anew for that.
struct BoxWatch: View {
    let asked: () -> Void
    let covers: (Bool) -> Void
    let comes: () async -> Void
    @Held private var isCovered: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.isInFront) private var isInFront

    init(box: String, asked: @escaping () -> Void, covers: @escaping (Bool) -> Void, comes: @escaping () async -> Void) {
        (self.asked, self.covers, self.comes) = (asked, covers, comes)
        _isCovered = Held { $0.isCovered(box) }
    }

    var body: some View {
        Color.clear
            .onChange(of: model.focus) { asked() }
            .onChange(of: isCovered) { _, now in covers(now) }
            .task(id: isInFront) {
                // The page is seen first. Then there's time for this.
                if isInFront, (try? await Task.sleep(for: .milliseconds(40))) != nil { await comes() }
            }
    }
}

/// The box to write in, as glass over the talk: a button for what else there is, the field, and at its end
/// the button to talk, to send, or to stop. A slash opens the commands above it.
struct Composer<Mark: View, Tail: View>: View {
    @Binding var text: String
    var prompt: String
    /// What a message can begin with here: the app's own, and the agent's.
    var ours: [Command]
    var agents: [Command]
    var isWorking = false
    /// The name that the model's `focus` has when this field is to take the keys.
    var focusKey: String
    /// Whether this is where the user sees that talk. It can have a box on another page too, which mustn't take the keys for it.
    var isHere: () -> Bool = { true }
    /// Whether what was written can't go out now. Then it stays in the box, with its files.
    var holds: (String) -> Bool = { _ in false }
    var send: (String) -> Void
    var stop: () -> Void
    var addFiles: () -> Void
    /// Starts listening, where the app can.
    var talk: (() -> Void)?
    /// What stands in the box after the words, before the button.
    @ViewBuilder var tail: Tail
    /// The sign of the agent, for the commands that are its own.
    @ViewBuilder var mark: Mark

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isPicture) private var isPicture
    @Environment(\.pagePlace) private var around
    @FocusState private var isFocused: Bool
    /// Whether the list is open by its button, with all there is.
    @State private var showsAll = false
    /// Whether the list was closed by hand for what is written now.
    @State private var isDismissed = false
    /// How often something that was written had to stay.
    @State private var held = 0
    @State private var picked = 0
    /// The line of it that shows all its words: the one a key went to last. The pointer opens and closes none, as the others would
    /// slip away under it.
    @State private var opened = 0
    /// Whether the box had the keys when a panel came to lie over it, to give them back after.
    @State private var hadKeys = false
    /// Where the caret stood then.
    @State private var caret: NSRange?

    /// Whether something lies over this box. Then the keys are for that, and Escape takes it away.
    private var isCovered: Bool { model.isCovered(focusKey) }

    private var typed: String { text.trimmingCharacters(in: .newlines) }
    private var isOpen: Bool { showsAll || (!isDismissed && Commands.opens(typed)) }

    private var offers: [Offer] {
        let commands = Commands.list(ours: ours, agents: agents, typed: showsAll ? "/" : typed).map { Offer(kind: .command($0)) }
        return showsAll ? [Offer(kind: .files)] + commands : commands
    }

    var body: some View {
        let offers = isOpen ? offers : []
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                withAnimation(Motion.quick) {
                    showsAll.toggle()
                    pick(0)
                }
                isFocused = true
            } label: {
                Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                    .rotationEffect(.degrees(showsAll ? 45 : 0))
                    .foregroundStyle(theme.text2)
                    .frame(width: 40, height: 40)
                    .glass(.control, radius: 20)
            }
            .buttonStyle(PressStyle(scale: 0.92))
            .help("Commands, files and photos")
            .accessibilityLabel("Commands and files")
            field
        }
        // The list hangs over the box, and takes no room of its own: what was said stays where it is.
        // It stands on a line with no height at the top of the box, so it is as tall as it needs to be.
        .overlay(alignment: .top) {
            Color.clear.frame(maxWidth: .infinity).frame(height: 0)
                .overlay(alignment: .bottom) { AsidePlace(box: focusKey).fixedSize(horizontal: false, vertical: true) }
                .overlay(alignment: .bottomLeading) {
                    if isOpen {
                        SlashMenu(
                            offers: offers, picked: min(picked, max(0, offers.count - 1)), opened: opened, typed: showsAll ? "" : typed,
                            point: { picked = $0 }, choose: choose
                        ) { mark }
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .bottomLeading)))
                    }
                }
        }
        // Each letter that is typed leaves fewer commands. The list stands on the box while it gets shorter, so this is said out here.
        .animation(Motion.quick, value: offers.map(\.id))
        .animation(Motion.quick, value: isOpen)
        .onChange(of: text) {
            guard !givesAside() else { return }
            isDismissed = false
            pick(0)
            if showsAll, !text.isEmpty { showsAll = false }
        }
        .background(BoxWatch(box: focusKey, asked: takeFocus, covers: { covered in
            // What is typed under a panel would be written, and sent, without being seen.
            if covered {
                hadKeys = isFocused
                caret = isFocused ? FieldDrops.editor(of: text)?.selectedRange() : nil
                isFocused = false
            } else if hadKeys {
                isFocused = true
            }
        }, comes: {
            // Whoever comes to a talk can say something at once, unless they type elsewhere.
            if model.focus == focusKey { takeFocus() } else if isCovered { hadKeys = true } else if !isPicture, model.boxInSight == focusKey, AppDelegate.nobodyTypes { await $isFocused.take() }
        }))
        .onAppear(perform: takeFocus)
    }

    /// What goes with the next message from this box.
    private var files: [Attachment] { model.attachments(in: focusKey) }

    /// What is asked on the side has a bubble of its own. Until that has the keys, what is typed here is for it.
    private func givesAside() -> Bool {
        if let words = Commands.aside(text) {
            text = ""
            model.openAside(in: focusKey, with: words)
            return true
        }
        guard !text.isEmpty, model.isAsideComing(to: focusKey) else { return false }
        model.asides[focusKey]?.draft += text
        text = ""
        return true
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !files.isEmpty {
                GivenStrip(files: files) { model.detach($0, from: focusKey) }
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                    .transition(.standsAbove)
            }
            line
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 40)
        .typesAnywhere()
        .glassThatGrowsUp(radius: 20)
        .animation(Motion.quick, value: files.map(\.id))
        .onChange(of: isFocused, initial: true) { _, has in
            if has { model.typingIn = focusKey } else { leaves() }
            // The editor is there a moment after the field has the keys.
            guard has else { return }
            Task {
                FieldDrops.teachTheOneInUse()
                FieldDrops.putCaret(in: text, at: caret)
                caret = nil
            }
        }
        .onDisappear(perform: leaves)
    }

    /// Nobody types here anymore. The box of the same talk on another page may have the keys by now.
    private func leaves() { if model.typingIn == focusKey, isHere() { model.typingIn = nil } }

    private var line: some View {
        HStack(alignment: .bottom, spacing: 6) {
            HintField(prompt, text: $text, axis: .vertical)
                .font(.ui(13.5))
                .lineLimit(1...6)
                .focused($isFocused)
                .onReturn(submit)
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.tab) { fill() }
                .onKeyPress(.escape) { escape() }
                .padding(.vertical, 11)
                .growsUp()
            tail.padding(.bottom, 7)
            let isEmpty = typed.isEmpty && files.isEmpty
            ZStack {
                if isWorking, isEmpty {
                    StopButton(action: stop).transition(.pops)
                } else if !isEmpty {
                    // What is still on its way to the server goes with the message, so the message waits for it.
                    SendButton(action: submit).disabled(model.isGiving(in: focusKey))
                        .modifier(ShakesHead(times: CGFloat(held), isStill: model.reducesMotion))
                        .animation(.easeOut(duration: 0.36), value: held)
                        .transition(.pops)
                } else if let talk {
                    Button(action: talk) {
                        Image(systemName: "mic").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text2)
                            .frame(width: 28, height: 28).contentShape(Circle())
                    }
                    .buttonStyle(PressStyle(scale: 0.88))
                    .help("Hold ⌥Space anywhere, and talk")
                    .accessibilityLabel("Talk")
                    .transition(.pops)
                }
            }
            // Its room is there before it is, so that the words don't have to move for it.
            .frame(minWidth: 28)
            .animation(Motion.quick, value: [isWorking, isEmpty])
            .padding(.bottom, 6)
        }
    }

    private func takeFocus() {
        guard model.focus == focusKey, isHere(), !around.isBehind else { return }
        model.focus = nil
        // The box can count as the one with the keys though its window gave them to nobody. Then it has to ask anew.
        if isFocused, AppDelegate.nobodyTypes { isFocused = false }
        Task { await $isFocused.take() }
    }

    private func move(_ by: Int) -> KeyPress.Result {
        guard isOpen, !isCovered, !FieldDrops.isComposing else { return .ignored }
        let count = offers.count
        guard count > 0 else { return .handled }
        pick((min(picked, count - 1) + by + count) % count)
        return .handled
    }

    private func pick(_ index: Int) { (picked, opened) = (index, index) }

    /// Tab writes the chosen command into the field, for more to come after it.
    private func fill() -> KeyPress.Result {
        guard isOpen, !isCovered, !FieldDrops.isComposing, let offer = offers[safe: min(picked, offers.count - 1)] else { return .ignored }
        guard case .command(let command) = offer.kind else { return .ignored }
        showsAll = false
        text = "/\(command.name) "
        return .handled
    }

    /// Escape closes the list, and then the bubble with what is on the side. Without either, it stops the agent.
    private func escape() -> KeyPress.Result {
        guard !isCovered, !FieldDrops.isComposing else { return .ignored }
        if isOpen {
            showsAll = false
            isDismissed = true
            return .handled
        }
        if model.asides[focusKey] != nil {
            model.closeAside(in: focusKey)
            return .handled
        }
        guard isWorking else { return .ignored }
        stop()
        return .handled
    }

    private func submit() {
        guard !isCovered else { return }
        if isOpen, let offer = offers[safe: min(picked, offers.count - 1)] {
            choose(offer)
            return
        }
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty || !files.isEmpty, !model.isGiving(in: focusKey) else { return }
        guard !holds(said) else { return held += 1 }
        text = ""
        send(said)
    }

    /// A line of the list was chosen. A command that needs more words is written into the field, the rest runs.
    private func choose(_ offer: Offer) {
        showsAll = false
        switch offer.kind {
        case .files:
            addFiles()
        case .command(let command):
            if command.needsMore {
                text = "/\(command.name) "
                isFocused = true
            } else {
                text = ""
                send("/\(command.name)")
            }
        }
    }
}

/// The commands that a message can begin with, over the box: the best match first.
struct SlashMenu<Mark: View>: View {
    let offers: [Offer]
    let picked: Int
    /// The line that shows all its words. The others are cut after two lines.
    let opened: Int
    /// What was typed so far, to say so when nothing begins like it.
    var typed = ""
    /// The pointer went to a line of the list.
    var point: (Int) -> Void
    var choose: (Offer) -> Void
    @ViewBuilder var mark: Mark
    @Environment(\.theme) private var theme
    /// Where the pointer was as the list changed. A line that only comes to lie under it isn't meant.
    @State private var rested = NSEvent.mouseLocation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if offers.isEmpty {
                Text("No command begins like \(typed). Send it, and the agent reads it as it is.")
                    .font(.ui(12.5)).foregroundStyle(theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .transition(.swaps)
            } else {
                ScrollViewReader { proxy in
                    // As tall as its lines, up to seven or so: the box it hangs on says nothing about its height.
                    NoTaller(most: 272) {
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(offers.enumerated()), id: \.element.id) { index, offer in
                                    let isOn = index == picked
                                    Button { choose(offer) } label: { OfferLine(offer: offer, isOn: isOn, isOpen: index == opened) { mark } }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(isOn ? .isSelected : [])
                                        .onHover { if $0, NSEvent.mouseLocation != rested { point(index) } }
                                        // While it opens, all of it stays in sight.
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                                            if index == picked, index == opened { proxy.scrollTo(offer.id) }
                                        }
                                        .id(offer.id)
                                        .transition(.swaps)
                                }
                            }
                            .padding(6)
                        }
                        .scrollIndicators(.never)
                    }
                    .onChange(of: [AnyHashable(picked), AnyHashable(offers.map(\.id))]) {
                        rested = NSEvent.mouseLocation
                        if picked == opened, let offer = offers[safe: picked] { proxy.scrollTo(offer.id) }
                    }
                    // How high lines are that were never near is only guessed, so the way to one far off takes more than one step.
                    .task(id: opened) {
                        for _ in 0..<3 {
                            guard (try? await Task.sleep(for: .milliseconds(20))) != nil, let offer = offers[safe: opened] else { return }
                            proxy.scrollTo(offer.id)
                        }
                    }
                }
                .transition(.swaps)
                HStack(spacing: 12) {
                    hint("↑↓", "choose")
                    hint("tab", "fill in")
                    hint("↩", "run")
                    hint("esc", "close")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(theme.ink.opacity(0.04))
                .transition(.opacity)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .glass(.solid, radius: 16)
    }

    private func hint(_ key: String, _ does: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.round(10.5, .semibold)).foregroundStyle(theme.text2)
            Text(does).font(.ui(11)).foregroundStyle(theme.text3)
        }
    }
}

/// A line of that list: a command, what can come after it, and what it does. That goes on below where it doesn't fit beside them.
private struct OfferLine<Mark: View>: View {
    let offer: Offer
    let isOn: Bool
    /// Whether all is said that there is to say. Otherwise it's two lines at most.
    let isOpen: Bool
    @ViewBuilder var mark: Mark
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            switch offer.kind {
            case .files:
                Image(systemName: "paperclip").font(.system(size: 12, weight: .medium)).foregroundStyle(theme.text2).frame(width: 16, height: 16)
                Text("Add files or photos…").font(.ui(13, .medium))
                Spacer(minLength: 0)
            case .command(let command):
                words(of: command).frame(maxWidth: .infinity, alignment: .leading)
                // What the agent does itself carries its sign: the rest is the app's own.
                if !command.isOurs { mark.frame(width: 16, height: 16).opacity(0.9) }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 9)
        .background(Lozenge(isOn: isOn, radius: 10))
        .animation(Motion.quick, value: isOpen)
        .animation(Motion.hover, value: isOn)
        .contentShape(Rectangle())
    }

    private func words(of command: Command) -> some View {
        // An agent's commands can have names of any length. Under a long one the words begin on a line of their own, if they are many.
        let head = Double(command.name.count) * 7.6 + Double(command.hint.count) * 7, isLong = head > 210 && head + Double(command.about.count) * 6.4 > 440
        let place = isLong ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return place {
            Text("\(Text("/\(command.name)").font(.code(12.5, .semibold)).foregroundStyle(theme.text)) \(Text(command.hint).font(.code(11.5)).foregroundStyle(theme.text3))")
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if !command.about.isEmpty { OpeningText(Text(command.about), size: 12.5, color: theme.text2, lines: 2, isOpen: isOpen, hasArrow: false) }
        }
    }
}
