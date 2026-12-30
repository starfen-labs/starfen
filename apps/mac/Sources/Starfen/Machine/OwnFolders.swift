import StarfenKit
import SwiftUI

/// The folders that work got because it began without one: how long they stay, which ones there are, and what becomes of each.
struct OwnFoldersPart: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var showsAll = false

    /// As many as are shown before the user asks for all of them.
    private static let few = 4
    private static let never = 0

    var body: some View {
        if let tidying = model.world.machine.tidying {
            let all = model.ownFolders ?? [], there = all.filter { $0.status != .trashed }
            let shown = showsAll ? all : Array(all.prefix(Self.few))
            SettingsPart(title: "Temporary folders", foot: "Work that begins without a folder gets a new one. Its talk always stays, and Put back brings the folder back for as long as it is in the Trash.") {
                if !there.isEmpty {
                    Text("\(there.count) · \(OwnFolder.size(there.reduce(0) { $0 + $1.bytes }))").font(.ui(12)).foregroundStyle(theme.text3).monospacedDigit()
                        .contentTransition(.numericText())
                }
            } content: {
                FormRow(isFirst: true) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Move to the Trash after").font(.ui(13.5, .medium))
                        Text(tidying.isOn ? "Counted from the last use. What is at work or waits for you is spared." : "They stay until you move them yourself.")
                            .font(.ui(11.5)).foregroundStyle(theme.text3).fixedSize(horizontal: false, vertical: true)
                            .turns(tidying.isOn)
                    }
                    .padding(.vertical, 10)
                    Spacer(minLength: 8)
                    Segments(selection: days(tidying), options: options(tidying), height: 30).fixedSize()
                }
                ForEach(shown) { folder in FormRow { OwnFolderRow(folder: folder) }.transition(.folds) }
                if all.count > Self.few {
                    FormRow {
                        Button { withAnimation(Motion.fold) { showsAll.toggle() } } label: {
                            Text(showsAll ? "Show fewer" : "Show all \(all.count)").font(.ui(12.5, .medium)).foregroundStyle(theme.text(.glacier)).turns(showsAll)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .animation(Motion.fold, value: all.map(\.id))
            .task { model.perform(.lookAtOwnFolders) }
        }
    }

    private func days(_ tidying: Tidying) -> Binding<Int> {
        Binding { tidying.isOn ? tidying.days : Self.never } set: { days in
            model.perform(.setTidying(Tidying(isOn: days != Self.never, days: days == Self.never ? tidying.days : days)))
        }
    }

    /// One that was set elsewhere is there to see too.
    private func options(_ tidying: Tidying) -> [Segments<Int>.Option] {
        Set([7, 30, 90] + (tidying.isOn ? [tidying.days] : [])).sorted().map { .init(value: $0, title: "\($0) day\($0 == 1 ? "" : "s")") } + [.init(value: Self.never, title: "Never")]
    }
}

/// One of them: whose it is, how much it holds, and what can be done with it.
private struct OwnFolderRow: View {
    let folder: OwnFolder
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        let isAway = folder.status == .trashed
        Image(systemName: isAway ? "trash" : "folder").font(.system(size: 13, weight: .medium)).foregroundStyle(isAway ? theme.text3 : theme.text(.glacier)).frame(width: 20)
            .contentTransition(.symbolEffect(.replace))
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.ui(13.5, .medium)).foregroundStyle(isAway ? theme.text2 : theme.text).lineLimit(1).help(folder.path)
            Text(folder.about(model.clock)).font(.ui(11.5)).foregroundStyle(theme.text3).lineLimit(1).turns(folder.about(model.clock), .swaps)
        }
        Spacer(minLength: 8)
        Group {
            if isAway {
                Button("Put back") { model.perform(.bringBackOwnFolder(work: folder.id)) }.buttonStyle(.star(.plain, size: .small))
            } else {
                HStack(spacing: 6) {
                    Button { model.perform(.keepOwnFolder(work: folder.id, !folder.isKept)) } label: {
                        sign(folder.isKept ? "pin.fill" : "pin", isOn: folder.isKept)
                    }
                    .help(folder.isKept ? "It stays. Press to let it go like the others." : "Keep it for good")
                    .accessibilityLabel(folder.isKept ? "Let \(name) go like the others" : "Keep \(name)")
                    Button { model.perform(.throwAwayOwnFolder(work: folder.id)) } label: { sign("trash", isOn: false) }
                        .disabled(folder.status == .inUse)
                        .help(folder.status == .inUse ? "Someone works there right now" : "Move it to the Trash")
                        .accessibilityLabel("Move \(name) to the Trash")
                }
                .buttonStyle(PressStyle(scale: 0.9))
            }
        }
        .fixedSize()
        .transition(.swaps)
        .animation(Motion.quick, value: folder.status)
    }

    /// As its work is called now. Without that, the folder's own name has to do.
    private var name: String {
        let known = model.world.outline(folder.id)?.title ?? folder.name
        return known.isEmpty ? (folder.path as NSString).lastPathComponent : known
    }

    private func sign(_ symbol: String, isOn: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(isOn ? theme.text(.violet) : theme.text2)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 28, height: 28)
            .background(Circle().fill(isOn ? Brand.violet.opacity(0.18) : theme.ink.opacity(0.07)))
            .contentShape(Circle())
    }
}

/// Over the box of a piece of work whose folder is in the Trash.
struct FolderNote: View {
    let work: Work
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        if let since = work.folderAwaySince {
            HStack(spacing: 7) {
                Image(systemName: "trash").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(theme.text3)
                Text("Its folder went to the Trash \(model.clock.nearDay(since))").foregroundStyle(theme.text2).lineLimit(2)
                Button("Put back") { model.perform(.bringBackOwnFolder(work: work.id)) }
                    .buttonStyle(PressStyle()).fontWeight(.semibold).foregroundStyle(theme.text(.glacier)).fixedSize()
                    .help("So does the next thing you say here")
            }
            .font(.ui(12))
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .glass(.control, radius: 14)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}
