import StarfenKit
import SwiftUI

/// What a model is being picked for.
enum Picking: Hashable {
    /// A place in a line: whoever is there makes way for the new one. Behind the last one, it is one more.
    case line(Thinking.Line, at: Int)
    /// All that it may use of a provider.
    case provider(String)
}

extension AppModel {
    /// Opens the list for that, or closes it if it's open for that already.
    func pick(_ new: Picking) {
        if picking == new { stopPicking() } else { withAnimation(Motion.quick) { picking = new } }
    }

    func stopPicking() { withAnimation(.easeIn(duration: 0.15)) { picking = nil } }
}

/// What the list comes out of, such as the plus that was clicked.
private struct PickSpot: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Opens the list by itself where the user has to pick the first model, once there is something to pick from.
private struct AsksForTheFirst: ViewModifier {
    let provider: Provider?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.task(id: provider?.id) {
            // The row that it comes out of has to be in its place.
            guard provider != nil, (try? await Task.sleep(for: .milliseconds(600))) != nil, model.picking == nil else { return }
            model.pick(.line(.strong, at: 0))
        }
    }
}

extension View {
    func asksForTheFirst(_ provider: Provider?) -> some View { modifier(AsksForTheFirst(provider: provider)) }

    /// The list comes out of here, if it is this that a model is picked for.
    func opensPicker(_ picking: Picking, now: Picking?) -> some View {
        transformAnchorPreference(key: PickSpot.self, value: .bounds) { spot, here in if picking == now { spot = here } }
    }

    /// Lays the list over all there is, for as long as a model is picked. A click anywhere else puts it away.
    func showsPicker(_ model: AppModel) -> some View {
        overlayPreferenceValue(PickSpot.self) { spot in
            GeometryReader { room in
                if let picking = model.picking, let spot {
                    ComesOut(of: room[spot]) {
                        ZStack(alignment: .topLeading) {
                            Color.clear.contentShape(Rectangle()).onTapGesture(perform: model.stopPicking)
                            ModelPicker(picking: picking, from: room[spot], in: room.size)
                        }
                    }
                    .id(picking)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
        }
    }
}

/// All the models there are for something, by whose they are, in a sheet that comes out of what was clicked.
private struct ModelPicker: View {
    let picking: Picking
    let room: CGSize
    /// Where it came out. It stays there, also if that moves on while more are picked.
    @State private var spot: CGRect
    @State private var query = ""
    /// The row that the pointer or the keys are at.
    @State private var at: String?
    /// What there was to pick from when one was picked for a line. The list leaves as it was.
    @State private var last: [Row]?
    @FocusState private var hasKeys: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    init(picking: Picking, from spot: CGRect, in room: CGSize) {
        self.picking = picking
        self.room = room
        _spot = State(initialValue: spot)
    }

    private struct Row: Identifiable {
        let id: String
        let provider: Provider
        let offer: Provider.Offer
        let isOn: Bool
        /// Stands over the first one of its provider, where there is more than one.
        var head: String?
        var height: CGFloat { (offer.about.isEmpty ? 34 : 45) + (head == nil ? 0 : 27) }
    }

    private static let width: CGFloat = 300
    /// The most that it is tall, and from how many models on there is a field to look for one.
    private static let tall: CGFloat = 340, many = 8

    private func rows(_ words: String) -> [Row] {
        let thinking = model.world.personal.thinking
        var only: String?, others: [String] = [], chosen: String?
        switch picking {
        case .provider(let id): only = id
        case .line(let line, let place):
            let ids = thinking[line]
            if ids.indices.contains(place) { chosen = ids[place] } else { others = ids }
        }
        let found = thinking.offers(of: only, called: words)
        return found.flatMap { provider, offers in
            var rows = offers.compactMap { offer -> Row? in
                let id = Thinking.id(offer.id, of: provider.id)
                if others.contains(id) { return nil }
                return Row(id: id, provider: provider, offer: offer, isOn: only == nil ? id == chosen : thinking.model(id) != nil)
            }
            if only == nil, thinking.providers.count > 1, !rows.isEmpty { rows[0].head = provider.title }
            return rows
        }
    }

    var body: some View {
        let rows = last ?? rows(query), hasField = !query.isEmpty || rows.count >= Self.many
        let left = min(max(12, spot.minX - 18), room.width - Self.width - 12)
        // It goes down from there, unless only what is above has the room for it.
        let below = room.height - spot.maxY - 22, above = spot.minY - 70
        let around: CGFloat = 12 + (hasField ? 39 : 0) + (isForLine ? 41 : 0), all = rows.map(\.height).reduce(0, +)
        let isBelow = below >= min(Self.tall, all + around) || below >= above
        sheet(rows, hasField: hasField, all: all, seen: min(all, max(60, min(Self.tall, isBelow ? below : above) - around)))
            .frame(width: Self.width)
            .glass(.solid, radius: 19)
            .animation(Motion.quick, value: rows.map(\.id))
            .frame(height: isBelow ? below : spot.minY - 8, alignment: isBelow ? .top : .bottom)
            .offset(x: left, y: isBelow ? spot.maxY + 8 : 0)
            .onAppear { at = rows.first(where: \.isOn)?.id ?? rows.first?.id }
            .onDisappear { if model.picking == picking { model.picking = nil } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Models")
    }

    /// `all` is how tall its rows are, and `seen` how much of that there is room for.
    private func sheet(_ rows: [Row], hasField: Bool, all: CGFloat, seen: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasField { field(rows).padding(.bottom, 5) }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 0) {
                                if let head = row.head { GroupLabel(head).frame(height: 27).padding(.horizontal, 10) }
                                line(row)
                            }
                            .id(row.id)
                            .transition(.swaps)
                        }
                    }
                }
                .safeAreaPadding(.bottom, all > seen ? 18 : 0)
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: seen)
                // The last line that is seen fades, so that it shows that there are more.
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .black.opacity(all > seen ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 22)
                    }
                }
                .onChange(of: at) { if let at { scroll.scrollTo(at) } }
            }
            if rows.isEmpty {
                Text(query.isEmpty ? "There’s no other one yet." : "None is called that.").font(.ui(12.5)).foregroundStyle(theme.text3)
                    .padding(.horizontal, 10).frame(height: 34)
                    .transition(.swaps)
            }
            if isForLine { more }
        }
        .padding(6)
        .modifier(HasKeys(isOn: !hasField, hasKeys: $hasKeys))
        .onKeyPress(.downArrow) { move(1, rows) }
        .onKeyPress(.upArrow) { move(-1, rows) }
        .onKeyPress(.return) { choose(rows) }
        .onKeyPress(.space) { hasField ? .ignored : choose(rows) }
        .onKeyPress(.escape) { close() }
    }

    private var isForLine: Bool { if case .line = picking { true } else { false } }

    private func field(_ rows: [Row]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.text3).allowsHitTesting(false)
            HintField("Find a model", text: $query)
                .font(.ui(13))
                .focused($hasKeys).takesKeys($hasKeys)
                .onReturn { _ = choose(rows) }
                .onKeyPress(.downArrow) { move(1, rows) }
                .onKeyPress(.upArrow) { move(-1, rows) }
                .onKeyPress(.escape) { close() }
                .onChange(of: query) { at = self.rows(query).first?.id }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .typesAnywhere()
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(theme.ink.opacity(0.07)))
    }

    private func line(_ row: Row) -> some View {
        // Whoever thinks needs one to think with.
        let isLast = !isForLine && row.isOn && model.world.personal.thinking.models.count == 1
        return Button { choose(row) } label: {
            HStack(spacing: 10) {
                if isForLine { ProviderMark(row.provider, size: 15) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.offer.name).font(.ui(13, .medium)).foregroundStyle(theme.text).lineLimit(1).truncationMode(.middle)
                    if !row.offer.about.isEmpty { Text(row.offer.about).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(theme.text(.violet))
                    .opacity(row.isOn ? 1 : 0).scaleEffect(row.isOn ? 1 : 0.5)
            }
            .padding(.horizontal, 10)
            .frame(height: row.offer.about.isEmpty ? 34 : 45)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Brand.violet.opacity(at == row.id ? 0.2 : 0)))
            .animation(Motion.hover, value: at == row.id)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .disabled(isLast)
        .help(isLast ? "It needs one to think with" : "")
        .onHover { if $0 { at = row.id } }
        .animation(Motion.quick, value: row.isOn)
        .accessibilityAddTraits(row.isOn ? .isSelected : [])
    }

    /// Under the models for a line: what is enough for it, and the way to those of somebody else.
    private var more: some View {
        VStack(alignment: .leading, spacing: 0) {
            theme.edge.frame(height: 1).padding(.horizontal, 10).padding(.vertical, 3)
            Button {
                withAnimation(Motion.fold) { model.openThinking = "add" }
                model.stopPicking()
            } label: {
                Label("Add a provider…", systemImage: "plus").font(.ui(12.5, .medium)).foregroundStyle(theme.text2)
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading).frame(height: 34).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98))
        }
    }

    private func move(_ step: Int, _ rows: [Row]) -> KeyPress.Result {
        guard !FieldDrops.isComposing, !rows.isEmpty else { return .ignored }
        let now = rows.firstIndex { $0.id == at } ?? (step > 0 ? -1 : rows.count)
        at = rows[min(max(0, now + step), rows.count - 1)].id
        return .handled
    }

    private func choose(_ rows: [Row]) -> KeyPress.Result {
        guard !FieldDrops.isComposing, let row = rows.first(where: { $0.id == at }) else { return .ignored }
        choose(row)
        return .handled
    }

    private func choose(_ row: Row) {
        var new = model.world.personal.thinking
        switch picking {
        case .line(let line, let place):
            last = rows(query)
            new.put(row.id, at: place, in: line)
        case .provider: new.allow(row.offer, of: row.provider, !row.isOn)
        }
        model.perform(.setThinking(new))
        if isForLine { model.stopPicking() }
    }

    private func close() -> KeyPress.Result {
        guard !FieldDrops.isComposing else { return .ignored }
        model.stopPicking()
        return .handled
    }
}

/// Gives a list the keys where it has no field that takes them.
private struct HasKeys: ViewModifier {
    let isOn: Bool
    let hasKeys: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if isOn { content.focusable().focused(hasKeys).focusEffectDisabled().takesKeys(hasKeys) } else { content }
    }
}
