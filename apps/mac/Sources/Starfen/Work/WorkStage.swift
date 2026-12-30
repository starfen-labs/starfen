import StarfenKit
import SwiftUI

/// The files that changed since a point, the lines of one of them, and the points to go back to.
struct ChangesView: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var shown: String?

    private var change: FileChange? {
        work.changes.first { $0.id == shown } ?? work.changes.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if work.changes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").font(.system(size: 22)).foregroundStyle(theme.text3)
                    Text("No file is different").font(.ui(13, .semibold)).foregroundStyle(theme.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.swaps)
            } else {
                HStack(spacing: 8) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(work.changes) { file in
                                FileTab(change: file, isOn: file.id == change?.id) { shown = file.id }.transition(.opacity)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    if let change, let path = Live.whole(change.path, in: work.folder, home: model.world.machine.home) {
                        LookButton(help: "Look at the file") { model.look(atFile: path, place: $0) } label: { RoundSign(symbol: "eye") }
                            .accessibilityLabel("Look at \(change.path)")
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
                .padding(.horizontal, 6)
                .transition(.swaps)
                ZStack(alignment: .topLeading) {
                    DiffView(lines: change?.lines ?? [], file: change?.path ?? "").id(change?.id).transition(.swaps)
                }
                .padding(.horizontal, 6)
                .transition(.swaps)
                Spacer(minLength: 8)
            }
            // Only whoever has it can take it back to a point.
            if work.checkpoints.count > 0, work.elsewhere == nil {
                Scrubber(work: work)
                    .padding(.horizontal, 6)
            }
        }
        .animation(Motion.quick, value: work.changes.map(\.id))
        .animation(Motion.quick, value: change?.id)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// A file in the row above a diff.
struct FileTab: View {
    let change: FileChange
    let isOn: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(change.path).foregroundStyle(isOn ? theme.text : theme.text2)
                if change.isNew { Text("new").fontWeight(.semibold).foregroundStyle(theme.text(.green)) }
                if change.added > 0 { Text("+\(change.added)").fontWeight(.semibold).foregroundStyle(theme.text(.green)) }
                if change.removed > 0 { Text("−\(change.removed)").fontWeight(.semibold).foregroundStyle(theme.text(.flare)) }
            }
            .font(.code(11.5))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.ink.opacity(isOn ? 0.14 : 0.05)))
        }
        .buttonStyle(PressStyle())
    }
}

/// The lines of a file that changed: what went in green, what came out in red.
struct DiffView: View {
    let lines: [DiffLine]
    let file: String
    @Environment(\.theme) private var theme

    /// The most lines that are shown. Of a file that was written anew there can be many thousands.
    static let most = 2000

    var body: some View {
        // A change that fits is shown whole, as high as it is. A longer one scrolls, so that what is under it stays.
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }.scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.well))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private var page: some View {
        if lines.isEmpty {
            Text("The lines of this file aren’t kept.").font(.ui(11.5)).foregroundStyle(theme.text3).padding(.horizontal, 12).padding(.vertical, 14)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                CodePage(lines: lines.prefix(Self.most).map { CodePage.Line(number: $0.number, text: $0.text, kind: $0.kind) }, file: file, hasSigns: true)
                if lines.count > Self.most {
                    Text("\(lines.count - Self.most) more lines aren’t shown.")
                        .font(.ui(11.5)).foregroundStyle(theme.text3).padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
        }
    }
}

/// The line of everything the user said: drag back to a point, and the files go back with it.
struct Scrubber: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    /// The points that have room on the line: the latest ones.
    private var points: [Checkpoint] { work.points }

    private var picked: Int {
        let point = work.point(picked: model.rewindTo)
        return points.firstIndex { $0.id == point?.id } ?? max(0, points.count - 1)
    }

    /// Where a point sits on the line, from 0 to 1. "now" is at 1.
    private func place(_ index: Int) -> CGFloat {
        let count = points.count
        guard count > 1 else { return 0 }
        return CGFloat(index) / CGFloat(count - 1) * (count == 2 ? 0.52 : 0.76)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { space in
                let width = space.size.width - 20
                // In a narrow place, or among many, only the point that is picked says what it is.
                let isNarrow = space.size.width < 470 || points.count > 4
                ZStack(alignment: .topLeading) {
                    Capsule().fill(theme.ink.opacity(0.14)).frame(width: width, height: 3).offset(x: 10, y: 9)
                    Capsule().fill(LinearGradient(colors: [Brand.violet, Brand.glacier], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(3, width * place(picked)), height: 3).offset(x: 10, y: 9)
                    ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                        let isAt = index == picked
                        let x = 10 + width * place(index)
                        Button {
                            withAnimation(Motion.spring) { model.rewindTo = point.id }
                            model.perform(.lookBack(work: work.id, to: point.id))
                        } label: {
                            Circle()
                                .fill(isAt ? Color.white : theme.windowBackground)
                                .frame(width: isAt ? 21 : 13, height: isAt ? 21 : 13)
                                .overlay(Circle().strokeBorder(isAt ? Brand.glacier : Brand.violet, lineWidth: isAt ? 3 : 2.5).padding(isAt ? -3 : -2.5))
                                .shadow(color: isAt ? Brand.glacier.opacity(0.8) : .clear, radius: 10)
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(PressStyle(scale: 0.85))
                        .help(point.time.map { "\(model.clock.time($0)) · \(point.title)" } ?? point.title)
                        .accessibilityLabel(point.time.map { "\(model.clock.time($0)), \(point.title)" } ?? point.title)
                        .position(x: x, y: 10.5)
                        if isAt || !isNarrow {
                            label(point, isAt: isAt, showsTitle: isAt || !isNarrow, at: x, in: space.size.width, isFirst: index == 0)
                        }
                    }
                    Circle().fill(theme.windowBackground).frame(width: 13, height: 13)
                        .overlay(Circle().strokeBorder(theme.ink.opacity(0.3), lineWidth: 2.5).padding(-2.5))
                        .position(x: 10 + width, y: 10.5)
                    Text("now").font(.ui(11)).foregroundStyle(theme.text3)
                        .frame(width: 60, alignment: .trailing)
                        .offset(x: 10 + width - 60, y: 28)
                }
                .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
            }
            .frame(height: 46)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(promise).font(.ui(12)).foregroundStyle(theme.text2).lineLimit(1).fixedSize()
                    Spacer(minLength: 8)
                    buttons
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(promise).font(.ui(12)).foregroundStyle(theme.text2).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        buttons
                    }
                }
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 2)
    }

    /// A point's time and what was said there: under its knob, and never past either end.
    private func label(_ point: Checkpoint, isAt: Bool, showsTitle: Bool, at x: CGFloat, in width: CGFloat, isFirst: Bool) -> some View {
        let words = HStack(spacing: 5) {
            if let time = point.time {
                Text(model.clock.time(time)).font(.round(11.5, .bold)).foregroundStyle(theme.text2)
            }
            if showsTitle || point.time == nil {
                Text(point.title).font(.ui(11, isAt ? .semibold : .regular)).foregroundStyle(isAt ? theme.text : theme.text3)
            }
        }
        .lineLimit(1)
        // The first one starts at the line's start, one near the end stops at it, the others sit under their knob.
        let reach = min(x, width - x)
        let side: Alignment = isFirst || x < width * 0.3 ? .leading : x > width * 0.7 ? .trailing : .center
        let frame: (x: CGFloat, width: CGFloat) = switch side {
        case .leading: (max(0, x - 10), width - max(0, x - 10) - 44)
        case .trailing: (0, min(width, x + 10))
        default: (x - reach + 44, 2 * reach - 88)
        }
        return words
            .frame(width: max(40, frame.width), alignment: side)
            .offset(x: frame.x, y: 28)
    }

    private var promise: String {
        let name = model.agentName(for: work)
        if work.changes.isEmpty { return "\(name) forgets what came after." }
        return "\(work.changes.count) file\(work.changes.count == 1 ? " goes" : "s go") back, and \(name) forgets what came after."
    }

    @ViewBuilder private var buttons: some View {
        Button("Fork from here") {
            guard points.indices.contains(picked) else { return }
            model.perform(.fork(work: work.id, from: points[picked].id))
        }
        .buttonStyle(.star(size: .small))
        .fixedSize()
        .help("Go on from this point in a new piece of work, and keep this one")
        Button("Rewind here") {
            guard points.indices.contains(picked) else { return }
            model.perform(.rewind(work: work.id, to: points[picked].id))
        }
        .buttonStyle(.star(.go, size: .small))
        .fixedSize()
    }
}
